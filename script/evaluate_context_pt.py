#!/usr/bin/env python3
"""Measure VSR-PT and its context reranker on the very same mouth crops.

Use the output of prepare_portuguese.py. No prompt is passed to the reader.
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
import vsr_pt


@torch.inference_mode()
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--pack", type=Path, default=Path(".build/vsr-pt"))
    parser.add_argument("--split", choices=["train", "valid"], default="valid")
    parser.add_argument("--beam", type=int, choices=[4, 10], default=10)
    parser.add_argument("--device", default="mps" if torch.backends.mps.is_available() else "cpu")
    args = parser.parse_args()
    verify(args.pack)
    torch.set_num_threads(4)
    model = vsr_pt.load(args.pack)
    model.encoder.to(args.device)
    model.device = args.device
    clips = words = changes = original = corrected = improved = worse = 0
    for uid, _, path, text in read_split(args.data, args.split):
        frames = read_video(path, 491) if path else []
        if not 1 <= len(frames) <= 490:
            sys.exit(f"Invalid frame count for {uid}")
        encoding = model.encode(frames, None).cpu()
        alternatives = []
        raw = model.decode(encoding, lambda: False, args.beam, alternatives=alternatives)
        proposal = suggest(raw, alternatives)
        expected = normalise(text).split()
        before = edit_distance(expected, normalise(raw).split())
        after = edit_distance(expected, normalise(proposal).split())
        words += len(expected)
        original += before
        corrected += after
        changes += proposal != raw
        improved += after < before
        worse += after > before
        clips += 1
    if not words:
        sys.exit("No reference words")
    print(f"{clips} clipes, {words} palavras, feixe {args.beam}")
    print(f"Original {original}/{words} ({original/words:.2%} WER)")
    print(f"Com contexto {corrected}/{words} ({corrected/words:.2%} WER)")
    print(f"{changes} alterações, {improved} melhores, {worse} piores")


if __name__ == "__main__":
    main()
