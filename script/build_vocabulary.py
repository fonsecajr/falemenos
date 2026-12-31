#!/usr/bin/env python3
"""Train the Portuguese decoder vocabulary from lowercase transcripts.

FLARE's English decoder spells 996 SentencePiece unigram pieces, all ASCII.
A Portuguese reader needs its own: accents included, and the reader's four
special symbols plus the pieces must fill a multiple of eight, as fairseq
expects of a dictionary.

    python script/build_vocabulary.py --transcripts data/train.wrd --out data/spm

Writes spm.model, spm.vocab and dict.wrd.txt: one "piece 1" line per piece in
SentencePiece order, because the reader numbers four specials and then the
file's lines. Print a coverage report for --heldout transcripts.
"""
from __future__ import annotations

import argparse
from collections import Counter
import os
from pathlib import Path
import sys
import tempfile
import unicodedata

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Engine"))
SPECIALS = 4  # <s>, <pad>, </s> and <unk>, numbered before the dictionary's lines
CONTROLS = 3  # <unk>, <s> and </s> inside a SentencePiece model


def normalise(line: str) -> str:
    """Lowercase letters, digits and single spaces. Punctuation is never read from lips."""
    line = unicodedata.normalize("NFC", line).lower()
    kept = [c if c == " " or unicodedata.category(c)[0] in "LN" else " " for c in line]
    return " ".join("".join(kept).split())


def coverage(model, lines: list[str]) -> str:
    """Share of words that are a single piece, and the pieces spent per word."""
    words = whole = pieces = 0
    for line in lines:
        row = model.encode(normalise(line), out_type=str)
        pieces += len(row)
        starts = [i for i, piece in enumerate(row) if piece.startswith("▁")]
        words += len(starts)
        whole += sum(b - a == 1 for a, b in zip(starts, starts[1:] + [len(row)]))
    return (f"{words} words: {whole / max(1, words):.1%} are one piece, "
            f"{pieces / max(1, words):.2f} pieces per word")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--transcripts", type=Path, nargs="+", required=True,
                    help="UTF-8 text with one utterance per line")
    ap.add_argument("--out", type=Path, required=True, help="Folder for spm.model, spm.vocab and dict.wrd.txt")
    ap.add_argument("--heldout", type=Path, help="Transcripts to report coverage on")
    ap.add_argument("--size", type=int, default=1020,
                    help="Pieces before the four specials. Four plus this must be a multiple of eight (default 1020)")
    ap.add_argument("--sentences", type=int, default=5_000_000,
                    help="Lines sampled from all inputs (default 5,000,000)")
    args = ap.parse_args()
    if args.size < 16 or (args.size + SPECIALS) % 8:
        ap.error("--size plus four must be a multiple of eight, such as 1020 or 508")
    import sentencepiece as spm
    from flare.small_decoder import load_symbols

    args.out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        corpus = Path(tmp) / "corpus.txt"
        alphabet, lines = Counter(), 0
        with corpus.open("w", encoding="utf-8") as out:
            for source in args.transcripts:
                for line in source.read_text(encoding="utf-8").splitlines():
                    text = normalise(line)
                    if text:
                        alphabet.update(text)
                        out.write(text + "\n")
                        lines += 1
        if not lines:
            raise SystemExit("The transcripts are empty")
        spm.SentencePieceTrainer.train(
            input=str(corpus), model_prefix=str(args.out / "spm"), model_type="unigram",
            vocab_size=args.size + CONTROLS, character_coverage=1.0,
            normalization_rule_name="identity", input_sentence_size=args.sentences,
            shuffle_input_sentence=True, num_threads=os.cpu_count() or 1)
    model = spm.SentencePieceProcessor(model_file=str(args.out / "spm.model"))
    pieces = [model.id_to_piece(i) for i in range(model.get_piece_size())
              if not any((model.is_control(i), model.is_unknown(i), model.is_unused(i)))]
    if len(pieces) != args.size:
        raise SystemExit(f"SentencePiece kept {len(pieces)} pieces, not {args.size}. Pass --size {len(pieces)} "
                         "if it plus four is a multiple of eight, or add more transcripts")
    # A character with no piece becomes <unk> for every word that spells it.
    missing = sorted(c for c in alphabet if c != " " and c not in {p.strip("▁") for p in pieces})
    if missing:
        raise SystemExit(f"No piece spells these characters: {''.join(missing)}")
    (args.out / "dict.wrd.txt").write_text("".join(f"{piece} 1\n" for piece in pieces), encoding="utf-8")
    symbols = load_symbols(args.out / "dict.wrd.txt")
    if symbols[SPECIALS:] != pieces or len(symbols) % 8:
        raise SystemExit("The reader would not number these pieces as trained")
    sample = model.encode(normalise(" ".join(sorted(alphabet))), out_type=int)
    if model.unk_id() in sample:
        raise SystemExit("The alphabet does not encode without <unk>")
    print(f"{len(pieces)} pieces, {len(symbols)} reader symbols, "
          f"from {lines} lines and {sum(c != ' ' for c in alphabet)} letters")
    heldout = (args.heldout or args.transcripts[0]).read_text(encoding="utf-8").splitlines()[:20_000]
    # A character outside the training text has no piece. Every word spelling
    # it in a transcript is one the reader can never be taught as written.
    unseen = sorted({c for line in heldout for c in normalise(line)} - set(alphabet))
    if unseen:
        print(f"Warning: no piece spells {''.join(unseen)} from the held-out text. "
              "Transcripts using it will not train. Add text with these letters.", file=sys.stderr)
    print(coverage(model, heldout))


if __name__ == "__main__":
    main()
