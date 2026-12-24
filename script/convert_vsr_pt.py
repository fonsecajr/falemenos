#!/usr/bin/env python3
"""Build a local, noncommercial Portuguese reader from the pinned Yeo et al. release."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import tempfile

from convert_flare import ROOT, SUPPORT, fetch, fingerprint
from pack_portuguese import PINS, PUNCTUATION

REV = "0114f5f1248a55507c551ed88a69bb978ec9f126"
REPO = f"https://raw.githubusercontent.com/JeongHun0716/vsr-low/{REV}/"
SOURCE = ("https://dl.dropboxusercontent.com/scl/fi/c8wyurx379zhbebwxn763/"
          "pt_mted_vox_avs_wer_47.9.pth?rlkey=2h3o4xcazmx4si2347gbrxwkv&dl=1")
SHA256 = "222ba9582bdd9d125d0117d76e6316af9faffd529a7139be11e44127746d0929"
DIGESTS = ROOT / "script/vsr-pt.sha256"
ASSETS = {
    "dict.wrd.txt": REPO + "spm/mted_vox_avs/pt/unigram1000_units.txt",
    "LICENSE": REPO + "LICENSE",
    "landmarks.task": SUPPORT["landmarks.task"],
    **{key: PINS[key][1] for key in PUNCTUATION},
}


def verify(folder):
    pins = dict(line.split()[::-1] for line in DIGESTS.read_text().splitlines())
    if set(pins) != set(ASSETS) | {"reader.safetensors", "manifest.json", "LICENSE.Punctuation"}:
        raise ValueError("Lista de arquivos VSR-PT incompleta.")
    if {p.name for p in folder.iterdir()} != set(pins):
        raise ValueError("O pacote VSR-PT tem arquivos extras ou ausentes.")
    for name, expected in pins.items():
        path = folder / name
        if path.is_symlink() or not path.is_file() or fingerprint(path) != expected:
            raise ValueError(f"Arquivo VSR-PT inválido: {name}")


def convert(source, output):
    if fingerprint(source) != SHA256:
        raise ValueError("O arquivo não corresponde ao modelo VSR-PT original.")
    import torch
    from safetensors.torch import save_file
    import vsr_pt

    # Only the pinned checkpoint is ever deserialized, never a user-supplied pickle.
    state = torch.load(str(source), map_location="cpu", weights_only=True, mmap=True)
    with torch.device("meta"):
        model = vsr_pt.Reader()
    model.load_state_dict(state, strict=True, assign=True)
    save_file(state, str(output / "reader.safetensors"))
    manifest = {
        "name": "vsr-pt", "decoder": "vsr-pt", "language": "pt",
        "dictionary": "dict.wrd.txt", "punctuation": list(PUNCTUATION),
        "licence": "CC BY-NC 4.0", "source": SOURCE, "source_sha256": SHA256,
        "authors": "Jeong Hun Yeo, Minsu Kim, Shinji Watanabe, Yong Man Ro (ICASSP 2024)",
        "project": "https://github.com/JeongHun0716/vsr-low",
        "conversion": "FP32 safetensors, Speechless MediaPipe alignment, incremental beam search",
        "preprocess": {"fps": 25, "size": 96, "input_crop": 88,
                       "lip_reference": [[102.074, 94.272], [156.361, 93.578],
                                         [129.004, 135.903], [129.313, 157.823]]},
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    (output / "LICENSE.Punctuation").write_text(
        "1-800-BAD-CODE/punctuation_fullstop_truecase_romance at revision\n"
        "1e8d395731a9e19471cee4b636f034e0cff7b405.\n\n" +
        (ROOT / "Engine/flare/LICENSE.Transformers").read_text(encoding="utf-8"), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / ".build/vsr-pt")
    parser.add_argument("--source", type=Path, help="Checkpoint .pth já baixado")
    parser.add_argument("--verify", action="store_true")
    args = parser.parse_args()
    if args.verify or args.out.exists():
        verify(args.out)
        return
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.out.parent) as tmp:
        output = Path(tmp) / "pack"
        output.mkdir()
        source = args.source
        if not source:
            source = Path(tmp) / "pt.pth"
            fetch(SOURCE, source)
        convert(source, output)
        for name, url in ASSETS.items():
            fetch(url, output / name)
        verify(output)
        output.rename(args.out)
    print(f"Leitor experimental em português pronto em {args.out}. Uso não comercial.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, FileNotFoundError) as error:
        raise SystemExit(str(error))
