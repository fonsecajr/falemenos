#!/usr/bin/env python3
"""Measure VSR-PT and its context reranker on the very same mouth crops.

Use the output of prepare_portuguese.py. No evaluation prompt is passed to the reader.
Only aggregate results are printed. Onset/offset detection is not evaluated.
"""
import argparse
from pathlib import Path
import sys

import torch

from train_portuguese import edit_distance, read_split, read_video
from build_vocabulary import normalise
from convert_vsr_pt import verify
from context_pt import suggest
from language_pt import LanguageModel
import personal_pt
import vsr_pt


@torch.inference_mode()
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--pack", type=Path, default=Path(".build/vsr-pt"))
    parser.add_argument("--split", choices=["train", "valid"], default="valid")
    parser.add_argument("--beam", type=int, choices=[4, 10], default=10)
    parser.add_argument("--crop-size", type=int, choices=[76, 88, 96], default=88)
    parser.add_argument("--lm-corpus", type=Path, help="Portuguese training text, one sentence per line")
    parser.add_argument("--personal", action="store_true", help="Fit on first six clips, score only the rest")
    parser.add_argument("--device", default="mps" if torch.backends.mps.is_available() else "cpu")
    args = parser.parse_args()
    verify(args.pack)
    torch.set_num_threads(4)
    model = vsr_pt.load(args.pack)
    model.encoder.to(args.device)
    model.device = args.device
    lm = LanguageModel(args.lm_corpus.read_text(encoding="utf-8").splitlines()) if args.lm_corpus else None
    updates = []
    gains = None
    baseline = 0
    clips = words = changes = original = corrected = improved = worse = 0
    with_options = with_better = best_possible = 0
    for uid, _, path, text in read_split(args.data, args.split):
        frames = read_video(path, 491) if path else []
        if not 1 <= len(frames) <= 490:
            sys.exit(f"Invalid frame count for {uid}")
        encoding = model.encode(frames, None, side=args.crop_size).cpu()
        if args.personal and len(updates) < 6:
            update = personal_pt.fit_take(model, encoding, text)
            if update is None:
                sys.exit(f"Invalid training take for {uid}")
            updates.append(update)
            if len(updates) == 6:
                gains = personal_pt.profile(torch.tensor(updates).mean(0).tolist())
            continue
        if gains is not None:
            base = model.decode(encoding, lambda: False, args.beam)
            baseline += edit_distance(normalise(text).split(), normalise(base).split())
            encoding = encoding * gains
        alternatives = []
        raw = model.decode(encoding, lambda: False, args.beam, alternatives=alternatives)
        proposal = lm.choose(raw, alternatives) if lm else suggest(raw, alternatives)
        expected = normalise(text).split()
        before = edit_distance(expected, normalise(raw).split())
        after = edit_distance(expected, normalise(proposal).split())
        # Retrospective diagnostic only. Never pass the reference to suggest().
        options = {candidate for candidate, _ in alternatives if candidate and candidate != raw}
        best = min([before] + [edit_distance(expected, normalise(option).split()) for option in options])
        with_options += bool(options)
        with_better += best < before
        best_possible += best
        words += len(expected)
        original += before
        corrected += after
        changes += proposal != raw
        improved += after < before
        worse += after > before
        clips += 1
    if not words:
        sys.exit("No reference words")
    print(f"{clips} clipes, {words} palavras, feixe {args.beam}, recorte {args.crop_size} px")
    if gains is not None:
        print(f"Sem perfil {baseline}/{words} ({baseline/words:.2%} WER)")
    print(f"Leitura visual {original}/{words} ({original/words:.2%} WER)")
    method = "Modelo de caracteres" if lm else "Correção contextual"
    print(f"{method} {corrected}/{words} ({corrected/words:.2%} WER)")
    print(f"{changes} alterações, {improved} melhores, {worse} piores")
    print(f"{with_options} clipes com alternativas próximas, {with_better} com opção melhor")
    print(f"Mínimo teórico com a referência: {best_possible}/{words} ({best_possible/words:.2%} WER)")


if __name__ == "__main__":
    main()
