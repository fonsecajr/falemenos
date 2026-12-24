"""Reproduce the compact Portuguese context counts from Common Voice (CC0)."""
from collections import Counter
import argparse
import gzip
import json
from pathlib import Path
import tempfile

from convert_flare import ROOT, fetch, fingerprint
from build_vocabulary import normalise

SOURCE = ("https://raw.githubusercontent.com/common-voice/common-voice/"
          "5a4c810093f785121d45fe2f6c6b034042a1b1b4/server/data/pt/sentence-collector.txt")
DIGEST = "bdabc8258ab0955aada07f75f31fae9fad8b1ca5d40899b92074610bb5aed13d"


def build(lines):
    counts = Counter()
    for line in lines:
        words = normalise(line).split()
        for size in (2, 3):
            counts.update(" ".join(words[i:i+size]) for i in range(len(words)-size+1))
    return {k: v for k, v in counts.items() if v >= 2}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "Engine/context_pt.json.gz")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        source = args.source or Path(tmp) / "pt.txt"
        if not args.source:
            fetch(SOURCE, source)
        if fingerprint(source) != DIGEST:
            raise SystemExit("O corpus não corresponde à revisão esperada.")
        counts = build(source.read_text(encoding="utf-8").splitlines())
    data = json.dumps(counts, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    with args.out.open("wb") as file:
        with gzip.GzipFile(filename="", mode="wb", fileobj=file, mtime=0) as out:
            out.write(data)
    print(f"{len(counts)} sequências em {args.out}")


if __name__ == "__main__":
    main()
