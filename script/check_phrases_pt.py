"""Offline diagnostics for the same CTC selection used by Shiu."""
from pathlib import Path
import re
import sys

import numpy as np
import torch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Engine"))
from personal_pt import tokenize
from vsr_pt import BLANK, load
from dictation_pt import costs, select as choose


@torch.inference_mode()
def main():
    torch.set_num_threads(2)
    model = load(ROOT / ".build/vsr-pt")
    source = (ROOT / "Sources/Shiu/Models/PracticePhrase.swift").read_text()
    corpus = source.split("enum PortugueseCorpus {")[1].split("static let all =")[0]
    texts = re.findall(r'text: "([^"]+)"', corpus)
    phrases = [tokenize(t, model.symbols) for t in texts]
    if len(phrases) != 66 or not all(phrases) or len(set(map(tuple, phrases))) != len(phrases):
        raise ValueError("Confira as frases, a cobertura e as colisões no vocabulário.")
    print(f"{len(phrases)} frases distintas no dicionário do VSR-PT.")

    # Artificial evidence tests plumbing only. These cutoffs are NOT calibrated for people.
    hits = false_matches = 0
    for index, ids in enumerate(phrases):
        path = [BLANK]
        for token in ids:
            path.extend([token, BLANK])
        logits = torch.full((len(path), len(model.symbols)), -12.)
        logits[range(len(path)), path] = 0.
        scores = costs(logits.log_softmax(-1), phrases)
        hits += choose(scores) == index
        # Repeat without the answer to expose substitutions, including lost negations.
        scores[index] = torch.inf
        false_matches += choose(scores) is not None
    print(f"CTC sintético com resposta na lista: {hits}/{len(phrases)}.")
    print(f"Aceites indevidos com resposta ausente: {false_matches}/{len(phrases)}.")
    assert hits == len(phrases)
    assert choose(torch.tensor([0.1, 0.1])) is None
    assert choose(torch.tensor([0.1, 0.2])) is None
    assert choose(torch.tensor([3., 4.])) is None
    # Check the real encoder and head against featureless crops, without a camera.
    rejected = 0
    for frames in (25, 50, 100):
        enc = model.encode(np.full((frames, 96, 96), 110, np.uint8), None)
        probs = model.ctc.ctc_lo(enc[0]).log_softmax(-1)
        rejected += choose(costs(probs, phrases)) is None
    print(f"Entradas uniformes rejeitadas pelo protótipo: {rejected}/3.")
    print("Teste de integração sem fala humana. Não mede precisão de leitura labial.")


if __name__ == "__main__":
    main()
