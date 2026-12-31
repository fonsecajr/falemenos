#!/usr/bin/env python3
"""Train a Portuguese decoder on the pretrained FLARE Large visual encoder.

FLARE was pretrained and fine-tuned on English video only, and its decoder
spells 996 ASCII pieces, so it can neither read Portuguese lips nor write
"não". As in FLARE's own fine-tuning recipe, the visual encoder is kept and a
new small Transformer decoder is trained on Portuguese mouth and face crops.

    script/prepare_portuguese.py --manifest clips.jsonl --out data
    script/build_vocabulary.py --transcripts data/train.wrd --out data/spm
    script/train_portuguese.py --data data --spm data/spm --flare "$FLARE" --out runs/pt-BR

`data` holds FLARE-style splits. {split}.tsv starts with a root path and then
one row per clip: id, face, lip, audio, frames, samples. {split}.wrd holds one
lowercase transcript per row. Videos are 96x96 grayscale at 25 fps. `--flare`
is an FLARE Large pack with encoder.safetensors. A folder without it starts
from random weights, which only serves to test the recipe.

FLARE reports 180k updates on 8 A100s for its 4,966-hour English fine-tune.
Expect far fewer hours of Portuguese and scale --steps to them.
"""
from __future__ import annotations

import argparse
import contextlib
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import math
from pathlib import Path
import random
import shutil
import sys
import time
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Engine"))

import cv2
import numpy as np
import torch
from torch import nn

from fast_beam import decode
from flare.encoder import FlareEncoder, frames_to_tensor
from flare.small_decoder import EOS, PAD, UNK, SmallDecoder, detokenise, load_symbols

FPS = 25


def read_split(folder: Path, split: str):
    lines = (folder / f"{split}.tsv").read_text(encoding="utf-8").splitlines()
    rows = [line.split("\t") for line in lines[1:] if line.strip()]
    words = (folder / f"{split}.wrd").read_text(encoding="utf-8").splitlines()
    if not rows or len(rows) != len(words):
        raise SystemExit(f"{split}: {len(rows)} clips and {len(words)} transcripts")
    root = Path(lines[0])
    if not root.is_absolute():
        root = folder / root
    for (uid, face, lip, _audio, _frames, _samples), text in zip(rows, words):
        if text.strip():
            yield uid, None if face == "null" else root / face, None if lip == "null" else root / lip, text


def frame_length(path: Path) -> int:
    """Frames at 25 fps a video holds, so a 30 fps crop is not counted as longer speech."""
    capture = cv2.VideoCapture(str(path))
    try:
        fps = capture.get(cv2.CAP_PROP_FPS) or FPS
        return int(capture.get(cv2.CAP_PROP_FRAME_COUNT) * FPS / fps)
    finally:
        capture.release()


def read_video(path: Path, limit: int) -> np.ndarray:
    capture = cv2.VideoCapture(str(path))
    frames = []
    try:
        while len(frames) < limit:
            ok, frame = capture.read()
            if not ok:
                break
            gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY) if frame.ndim == 3 else frame
            frames.append(gray if gray.shape == (96, 96) else cv2.resize(gray, (96, 96), interpolation=cv2.INTER_AREA))
    finally:
        capture.release()
    return np.stack(frames) if frames else np.zeros((0, 96, 96), np.uint8)


class Tokeniser:
    def __init__(self, spm: Path):
        import sentencepiece as sp
        self.model = sp.SentencePieceProcessor(model_file=str(spm / "spm.model"))
        self.symbols = load_symbols(spm / "dict.wrd.txt")
        self.index = {piece: i for i, piece in enumerate(self.symbols)}
        self.unknown = 0

    def __call__(self, text: str) -> list[int]:
        ids = [self.index.get(piece, UNK) for piece in self.model.encode(text, out_type=str)]
        self.unknown += ids.count(UNK)
        return ids

    def words(self, ids: list[int]) -> list[str]:
        return detokenise(ids, self.symbols).split()


@dataclass
class Clip:
    uid: str
    lip: Path | None
    face: Path | None
    frames: int
    tokens: list[int]


def load_clips(folder: Path, split: str, tokeniser: Tokeniser, min_frames: int, max_frames: int) -> list[Clip]:
    clips, short, fast = [], 0, 0
    for uid, face, lip, text in read_split(folder, split):
        if lip is None and face is None:
            continue
        frames = min(frame_length(path) for path in (lip, face) if path is not None)
        tokens = tokeniser(text)
        # Live decoding emits at most one piece per three frames plus eight.
        if frames < min_frames or frames > max_frames or not tokens:
            short += 1
        elif len(tokens) > frames // 3 + 8:
            fast += 1
        else:
            clips.append(Clip(uid, lip, face, frames, tokens))
    if short or fast:
        print(f"{split}: skipped {short} clips outside the duration range and {fast} too fast to decode", file=sys.stderr)
    if tokeniser.unknown:
        raise SystemExit(f"{split}: {tokeniser.unknown} pieces are missing from dict.wrd.txt. "
                         "Build it from the same spm folder.")
    if not clips:
        raise SystemExit(f"{split}: no usable clips")
    return clips


def batches(clips: list[Clip], max_frames: int, rng: random.Random) -> list[list[Clip]]:
    """Sort by length inside shuffled pots, so padding stays small and order varies."""
    shuffled = list(clips)
    rng.shuffle(shuffled)
    groups = []
    for start in range(0, len(shuffled), 8192):
        group, width = [], 0
        for clip in sorted(shuffled[start:start + 8192], key=lambda c: c.frames):
            width = max(width, clip.frames)
            if group and width * (len(group) + 1) > max_frames:
                groups.append(group)
                group, width = [], 0
            group.append(clip)
        if group:
            groups.append(group)
    rng.shuffle(groups)
    return groups


def load_frames(clip: Clip) -> tuple[np.ndarray, np.ndarray | None]:
    """A mouth video is the minimum. The face stream is dropped for a batch with any gap."""
    lip = read_video(clip.lip or clip.face, clip.frames)
    return lip, read_video(clip.face, clip.frames) if clip.lip and clip.face else None


def collate(group: list[Clip], loaded: list[tuple[np.ndarray, np.ndarray | None]], device) -> dict[str]:
    frames = max(len(lip) for lip, _ in loaded)
    width = max(len(clip.tokens) for clip in group) + 1
    lip = np.zeros((len(group), frames, 96, 96), np.uint8)
    face = np.zeros_like(lip) if all(pair[1] is not None for pair in loaded) else None
    pad = torch.ones(len(group), frames, dtype=torch.bool)
    # The decoder starts from </s> as fairseq's prev_output_tokens does.
    prev = torch.full((len(group), width), PAD, dtype=torch.long)
    target = torch.full((len(group), width), PAD, dtype=torch.long)
    for i, (clip, (mouth, whole)) in enumerate(zip(group, loaded)):
        lip[i, :len(mouth)] = mouth
        if face is not None and whole is not None:
            face[i, :len(whole)] = whole
        pad[i, :len(mouth)] = False
        n = len(clip.tokens)
        prev[i, :n + 1] = torch.tensor([EOS] + clip.tokens)
        target[i, :n + 1] = torch.tensor(clip.tokens + [EOS])
    return {"lip": lip, "face": face, "pad": pad.to(device), "prev": prev.to(device),
            "target": target.to(device), "tpad": target.eq(PAD).to(device)}


def frames_tensor(frames: np.ndarray | None, device) -> torch.Tensor | None:
    if frames is None:
        return None
    return torch.cat([frames_to_tensor(np.ascontiguousarray(sample), device, torch.float32) for sample in frames])


def loss_of(logp: torch.Tensor, target: torch.Tensor, smoothing: float) -> torch.Tensor:
    """Label-smoothed negative log-likelihood over the tokens that are not PAD."""
    pad = target.eq(PAD)
    nll = -logp.gather(-1, target[..., None]).squeeze(-1)
    smooth = -logp.mean(-1)
    return ((((1 - smoothing) * nll + smoothing * smooth) * ~pad).sum()) / (~pad).sum()


def edit_distance(a: list[str], b: list[str]) -> int:
    row = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        nxt = [i]
        for j, y in enumerate(b, 1):
            nxt.append(min(row[j] + 1, nxt[j - 1] + 1, row[j - 1] + (x != y)))
        row = nxt
    return row[-1]


def lr_factor(step: int, total: int, warmup: int, hold: int) -> float:
    """Fairseq's tri-stage schedule: warm up, hold, then decay linearly."""
    if step < warmup:
        return (step + 1) / warmup
    if step < warmup + hold:
        return 1.0
    return max(0.0, (total - step) / max(1, total - warmup - hold))


def export(encoder: FlareEncoder, decoder: SmallDecoder, folder: Path) -> None:
    from safetensors.torch import save_file
    folder.mkdir(parents=True, exist_ok=True)
    for name, module in (("encoder", encoder), ("decoder", decoder)):
        state = {k: v.detach().to("cpu", torch.float16).contiguous() for k, v in module.state_dict().items()}
        if not all(torch.isfinite(v).all() for v in state.values()):
            raise SystemExit(f"Non-finite values in {name}. Lower the learning rate.")
        save_file(state, str(folder / f"{name}.safetensors"))


@torch.inference_mode()
def validate(encoder, decoder, clips, tokeniser, args, device, pool) -> tuple[float, float]:
    """Validation loss and word error rate through the app's own greedy decoder."""
    encoder.eval()
    decoder.eval()
    picked = random.Random(0).sample(clips, min(len(clips), args.valid_clips))
    errors = words = 0
    total = count = 0.0
    reader = SimpleNamespace(decoder=decoder, symbols=tokeniser.symbols)
    for group in batches(picked, args.max_frames, random.Random(0)):
        batch = collate(group, list(pool.map(load_frames, group)), device)
        enc = encoder(frames_tensor(batch["lip"], device), frames_tensor(batch["face"], device), batch["pad"])
        logp = decoder(batch["prev"], enc, batch["tpad"], batch["pad"])
        total += loss_of(logp, batch["target"], 0).item() * len(group)
        count += len(group)
        for i, clip in enumerate(group):
            heard = decode(reader, enc[i:i + 1, :clip.frames].to(device), lambda: False, beam=1)
            reference = tokeniser.words(clip.tokens)
            errors += edit_distance(heard.split(), reference)
            words += len(reference)
    return total / max(1, count), errors / max(1, words)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data", type=Path, required=True)
    ap.add_argument("--spm", type=Path, required=True, help="Output folder of build_vocabulary.py")
    ap.add_argument("--flare", type=Path, required=True, help="FLARE Large pack whose encoder starts the reader")
    ap.add_argument("--out", type=Path, required=True,
                    help="Folder for the best encoder.safetensors and decoder.safetensors")
    ap.add_argument("--device", default="cuda" if torch.cuda.is_available() else
                    "mps" if torch.backends.mps.is_available() else "cpu")
    ap.add_argument("--steps", type=int, default=40_000)
    ap.add_argument("--warmup", type=int, default=2_000)
    ap.add_argument("--hold", type=int, default=4_000, help="Steps at full learning rate after warm-up")
    ap.add_argument("--freeze", type=int, default=2_000,
                    help="Train only the decoder for this many steps, as FLARE froze its encoder for half")
    ap.add_argument("--lr", type=float, default=1e-3, help="Decoder learning rate")
    ap.add_argument("--encoder-lr", type=float, default=1e-5)
    ap.add_argument("--label-smoothing", type=float, default=0.1)
    ap.add_argument("--clip", type=float, default=5.0)
    ap.add_argument("--max-frames", type=int, default=1600, help="Padded frames per batch")
    ap.add_argument("--min-frames", type=int, default=12, help="Shortest clip, half a second at 25 fps")
    ap.add_argument("--max-seconds", type=float, default=17.8, help="Longest clip, as the live capture ends")
    ap.add_argument("--validate-every", type=int, default=500)
    ap.add_argument("--valid-clips", type=int, default=400)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--threads", type=int, default=8, help="Video decoding threads")
    ap.add_argument("--resume", type=Path, help="state.pt from an interrupted run")
    args = ap.parse_args()
    if args.steps < 1 or args.freeze > args.steps or args.validate_every < 1:
        ap.error("check --steps, --freeze and --validate-every")
    torch.manual_seed(args.seed)
    random.seed(args.seed)
    device = torch.device(args.device)
    pool = ThreadPoolExecutor(max_workers=args.threads)

    tokeniser = Tokeniser(args.spm)
    # A run folder holds all a pack needs: both readers and the words they spell.
    args.out.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(args.spm / "dict.wrd.txt", args.out / "dict.wrd.txt")
    longest = round(args.max_seconds * FPS)
    train = load_clips(args.data, "train", tokeniser, args.min_frames, longest)
    valid = load_clips(args.data, "valid", tokeniser, args.min_frames, longest)
    print(f"{len(train)} training clips ({sum(c.frames for c in train) / (FPS * 3600):.3f} h), "
          f"{len(valid)} validation clips, {len(tokeniser.symbols)} symbols, {device}", flush=True)

    encoder = FlareEncoder()
    weights = args.flare / "encoder.safetensors"
    if weights.is_file():
        from safetensors.torch import load_file
        encoder.load_state_dict(load_file(str(weights)))
    else:
        print(f"No {weights}: the encoder starts from random weights.", file=sys.stderr)
    encoder.to(device).eval().requires_grad_(False)
    # fairseq's TransformerDecoder initialisation. The loaded English decoder
    # never needed it here because its trained weights replaced the defaults.
    decoder = SmallDecoder(vocab=len(tokeniser.symbols)).to(device)
    with torch.no_grad():
        nn.init.normal_(decoder.embed_tokens.weight, mean=0, std=768 ** -0.5)
        decoder.embed_tokens.weight[PAD].zero_()
        for module in decoder.modules():
            if isinstance(module, nn.Linear):
                nn.init.xavier_uniform_(module.weight)
                module.bias.zero_()
    optimizer = torch.optim.Adam([
        {"params": list(decoder.parameters()), "lr": args.lr},
        {"params": list(encoder.parameters()), "lr": args.encoder_lr}], betas=(0.9, 0.98))
    step, best, frozen = 0, math.inf, True
    if args.resume:
        saved = torch.load(args.resume, map_location=device, weights_only=True)
        encoder.load_state_dict(saved["encoder"])
        decoder.load_state_dict(saved["decoder"])
        optimizer.load_state_dict(saved["optimizer"])
        step, best, frozen = saved["step"], saved["best"], saved["frozen"]
    bf16 = device.type == "cuda" and torch.cuda.is_bf16_supported()
    precision = torch.autocast("cuda", dtype=torch.bfloat16) if bf16 else contextlib.nullcontext()

    def set_frozen(value: bool) -> None:
        # A frozen encoder runs in eval mode, so dropout does not blur its features.
        encoder.requires_grad_(not value)
        encoder.train(not value)

    set_frozen(frozen)
    started = time.monotonic()
    rng = random.Random(args.seed + step)
    while step < args.steps:
        for group in batches(train, args.max_frames, rng):
            if step >= args.steps:
                break
            if (step < args.freeze) != frozen:
                frozen = step < args.freeze
                set_frozen(frozen)
            factor = lr_factor(step, args.steps, args.warmup, args.hold)
            for base, rate in zip(optimizer.param_groups, (args.lr, args.encoder_lr)):
                base["lr"] = rate * factor
            batch = collate(group, list(pool.map(load_frames, group)), device)
            optimizer.zero_grad(set_to_none=True)
            with precision:
                if frozen:
                    # Use bounded temporal blocks on Metal. Clone outside inference mode
                    # so decoder gradients can safely save the encoder output.
                    with torch.inference_mode():
                        features = encoder(frames_tensor(batch["lip"], device),
                                           frames_tensor(batch["face"], device), batch["pad"])
                    enc = features.clone()
                else:
                    enc = encoder(frames_tensor(batch["lip"], device), frames_tensor(batch["face"], device), batch["pad"])
                logp = decoder(batch["prev"], enc, batch["tpad"], batch["pad"])
            loss = loss_of(logp.float(), batch["target"], args.label_smoothing)
            if not torch.isfinite(loss):
                raise SystemExit(f"Loss is not finite at step {step}. Lower the learning rate.")
            loss.backward()
            torch.nn.utils.clip_grad_norm_(list(decoder.parameters()) + list(encoder.parameters()), args.clip)
            optimizer.step()
            step += 1
            if step % min(50, max(1, args.steps // 10)) == 0:
                print(f"step {step}/{args.steps} loss {loss.item():.3f} lr {factor:.3f} "
                      f"{step * 60 / (time.monotonic() - started):.0f}/min", flush=True)
            if step % args.validate_every == 0 or step == args.steps:
                valid_loss, wer = validate(encoder, decoder, valid, tokeniser, args, device, pool)
                print(f"step {step}: valid loss {valid_loss:.3f}, WER {wer:.1%}"
                      f"{', best so far' if wer < best else ''}", flush=True)
                set_frozen(frozen)
                if wer < best:
                    best = wer
                    export(encoder, decoder, args.out)
                torch.save({"encoder": encoder.state_dict(), "decoder": decoder.state_dict(),
                            "optimizer": optimizer.state_dict(), "step": step, "best": best,
                            "frozen": frozen}, args.out / "state.pt")
                started = time.monotonic()
    if not (args.out / "decoder.safetensors").is_file():
        export(encoder, decoder, args.out)
    print(f"Best validation WER {best:.1%}. Pack {args.out} with script/pack_portuguese.py.")


if __name__ == "__main__":
    main()
