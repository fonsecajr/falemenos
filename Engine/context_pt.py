"""Conservative reranking of the visual decoder's completed Portuguese hypotheses."""
from difflib import SequenceMatcher
from functools import lru_cache
import gzip
import json
import math
from pathlib import Path
import unicodedata


def fold(word):
    return "".join(c for c in unicodedata.normalize("NFD", word.casefold())
                   if not unicodedata.combining(c))


PROTECTED = set("""
nao nunca nem sem nada nenhum nenhuma jamais ninguem sim positivo negativo
antes depois mais menos maior menor com contra para por esta esse isso aqui ali
ligar desligar abrir fechar apagar salvar aceitar cancelar enviar excluir remover
esquerda direita hoje amanha ontem segunda terca quarta quinta sexta sabado domingo
zero um uma dois duas tres quatro cinco seis sete oito nove dez onze doze treze
catorze quatorze quinze dezesseis dezassete dezessete dezoito dezenove vinte trinta
quarenta cinquenta sessenta setenta oitenta noventa cem cento mil milhao milhoes
primeiro primeira segundo terceira ultimo ultima metade dobro
""".split())


@lru_cache(maxsize=1)
def counts():
    with gzip.open(Path(__file__).with_name("context_pt.json.gz"), "rt", encoding="utf-8") as file:
        return json.load(file)


def support(words, i, frequencies):
    # Only evidence spanning the changed word should influence the decision.
    return max((frequencies.get(" ".join(words[j:j+n]), 0) * (n - 1)
                for n in (2, 3) for j in range(max(0, i-n+1), min(i+1, len(words)-n+1))),
               default=0)


def suggest(original, alternatives):
    """Choose one close, better-supported candidate. Never synthesize a new sentence."""
    words = original.split()
    if len(words) < 2 or not alternatives:
        return original
    best, choice = 0., original
    for candidate, gap in alternatives:
        if not 0 <= gap < 1.2:
            continue
        proposed = candidate.split()
        if len(proposed) != len(words):
            continue
        changed = [i for i, pair in enumerate(zip(words, proposed)) if pair[0] != pair[1]]
        if len(changed) != 1:
            continue
        i = changed[0]
        a, b = fold(words[i]), fold(proposed[i])
        if (min(len(a), len(b)) < 4 or not a.isalpha() or not b.isalpha()
                or a in PROTECTED or b in PROTECTED or a[0] != b[0]
                or SequenceMatcher(None, a, b).ratio() < .75):
            continue
        before = support(words, i, counts())
        after = support(proposed, i, counts())
        if after < 4 or after < 4 * (before + 1):
            continue
        gain = min(1.2, .38 * math.log((after + 1) / (before + 1))) - gap
        if gain > best:
            best, choice = gain, candidate
    return choice
