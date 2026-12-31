#!/usr/bin/env python3
"""Assemble and verify the Portuguese language pack the app bundles.

    python script/pack_portuguese.py assemble --run runs/pt-BR --flare "$FLARE" --out .build/flare-pt-BR
    python script/pack_portuguese.py verify --out .build/flare-pt-BR --digests .build/flare-pt-BR.sha256

`assemble` copies the reader trained by train_portuguese.py, the face tracker
and preprocessing of the English FLARE pack, and the punctuation and truecasing
model that covers Portuguese. The English manifest predates language packs, so
it says nothing about its language. This one names "pt-BR", its dictionary and
the pair of files that punctuate, which is all live.py needs to switch.

The build then takes the pack and the digest list `assemble` writes next to it:

    SPEECHLESS_FLARE_DIR="$PWD/.build/flare-pt-BR" \\
    SPEECHLESS_FLARE_DIGESTS="$PWD/.build/flare-pt-BR.sha256" ./script/build_and_run.sh
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Engine"))
sys.path.insert(0, str(ROOT / "script"))
from convert_flare import digest

LANGUAGE = "pt-BR"
DICTIONARY = "dict.wrd.txt"
PUNCTUATION = ("sp.model", "model.onnx")
TENSORS = {"encoder.safetensors": 636, "decoder.safetensors": 159}  # FLARE Large and its small decoder
PUNCT = "https://huggingface.co/1-800-BAD-CODE/punctuation_fullstop_truecase_romance/resolve/1e8d395731a9e19471cee4b636f034e0cff7b405/"
PINS = {  # SHA-256 at the pinned revision, Apache-2.0
    "sp.model": ("e280feacd179d1eac4968298b126b342eeb949443a5dbeb3a0dec9c6bad14db3", PUNCT + "sp.model"),
    "model.onnx": ("66963a466ac42871e8e021db4cdf75cca91e022dec5d8e264fdd62e79aa4c968", PUNCT + "model.onnx"),
}


def fingerprint(path: Path) -> str:
    with path.open("rb") as file:
        return digest(file)


def fetch(url: str, path: Path) -> None:
    subprocess.run(["curl", "--fail", "--location", "--retry", "3", "--proto", "=https",
                    "--output", str(path), url], check=True)


def assemble(run: Path, flare: Path, out: Path, punctuation: Path | None) -> None:
    trained = {name: run / name for name in ("encoder.safetensors", "decoder.safetensors", DICTIONARY)}
    missing = [str(path) for path in trained.values() if not path.is_file()]
    if missing:
        raise SystemExit("Train the reader first. Missing: " + ", ".join(missing))
    english = json.loads((flare / "manifest.json").read_text())
    if english.get("decoder") != "small" or "lip_reference" not in english.get("preprocess", {}):
        raise SystemExit(f"{flare} is not an FLARE Large pack with the shared preprocessing")
    out.mkdir(parents=True, exist_ok=True)
    if out.exists() and any(out.iterdir()):
        raise SystemExit(f"{out} is not empty. Choose a fresh folder.")
    for path in trained.values():
        shutil.copyfile(path, out / path.name)
    shutil.copyfile(flare / "landmarks.task", out / "landmarks.task")
    shutil.copyfile(ROOT / "Engine/flare/LICENSE.FLARE", out / "LICENSE")
    (out / "LICENSE.Punctuation").write_text(
        "1-800-BAD-CODE/punctuation_fullstop_truecase_romance at revision\n"
        "1e8d395731a9e19471cee4b636f034e0cff7b405.\n\n" +
        (ROOT / "Engine/flare/LICENSE.Transformers").read_text(encoding="utf-8"), encoding="utf-8")
    with tempfile.TemporaryDirectory() as tmp:
        for name in PUNCTUATION:
            source = (punctuation / name) if punctuation and (punctuation / name).is_file() else Path(tmp) / name
            if not source.is_file():
                fetch(PINS[name][1], source)
            if fingerprint(source) != PINS[name][0]:
                raise SystemExit(f"Unexpected punctuation file: {name}")
            shutil.copyfile(source, out / name)
    manifest = {
        "name": f"flare-large-{LANGUAGE}", "decoder": "small", "language": LANGUAGE,
        "dictionary": DICTIONARY, "dtype": "float16",
        "punctuation": list(PUNCTUATION),
        "punctuation_source": {name: PINS[name][1] for name in PUNCTUATION},
        "encoder_source": english.get("source", "FLARE Large"),
        "preprocess": english["preprocess"],
    }
    (out / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    lines = "".join(f"{fingerprint(out / name)}  {name}\n" for name in sorted(p.name for p in out.iterdir()))
    digests = out.with_suffix(".sha256")
    digests.write_text(lines, encoding="utf-8")
    verify(out, digests)
    print(f"Verified {LANGUAGE} pack at {out}. Build with SPEECHLESS_FLARE_DIGESTS={digests}")


def verify(out: Path, digests: Path) -> None:
    required = digests.read_text().splitlines()
    if len(required) < 2:
        raise ValueError("Incomplete digest list")
    names = []
    for line in required:
        expected, name = line.split()
        path = out / name
        if path.is_symlink() or not path.is_file() or fingerprint(path) != expected:
            raise ValueError(f"Invalid asset: {name}")
        names.append(name)
    if set(names) != {p.name for p in out.iterdir()}:
        raise ValueError("The pack and its digest list name different files")
    manifest = json.loads((out / "manifest.json").read_text())
    if (manifest.get("decoder") != "small" or not str(manifest.get("language", "")).startswith("pt")
            or manifest.get("dictionary") != DICTIONARY or manifest.get("punctuation") != list(PUNCTUATION)):
        raise ValueError("Not a Portuguese reader pack")
    from safetensors import safe_open
    for name, count in TENSORS.items():
        with safe_open(out / name, framework="numpy") as handle:
            keys = handle.keys()
            if len(keys) != count:
                raise ValueError(f"Unexpected FLARE architecture in {name}")
            if name.startswith("decoder"):
                rows = handle.get_slice("embed_tokens.weight").get_shape()[0]
                pieces = sum(1 for line in (out / DICTIONARY).read_text(encoding="utf-8").splitlines() if line.strip())
                if rows != pieces + 4:
                    raise ValueError("Decoder vocabulary mismatch")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=("assemble", "verify"))
    ap.add_argument("--run", type=Path, help="Output folder of train_portuguese.py")
    ap.add_argument("--flare", type=Path, help="English FLARE pack with manifest.json and landmarks.task")
    ap.add_argument("--out", type=Path, required=True, help="Pack folder to create or check")
    ap.add_argument("--punctuation", type=Path, help="Folder holding sp.model and model.onnx, to skip the download")
    ap.add_argument("--digests", type=Path, help="Digest list to check the pack against")
    args = ap.parse_args()
    if args.command == "verify":
        if not args.digests:
            ap.error("verify needs --digests")
        verify(args.out, args.digests)
        print(f"Verified {args.out}")
    elif not (args.run and args.flare):
        ap.error("assemble needs --run and --flare")
    else:
        assemble(args.run, args.flare, args.out, args.punctuation)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, FileNotFoundError) as problem:
        raise SystemExit(str(problem))
