"""Experimental character language model for offline comparison of VSR hypotheses."""
from collections import Counter
import math
from build_vocabulary import normalise
from context_pt import PROTECTED, fold


class LanguageModel:
    """Interpolated character 1- to 5-grams with additive backoff."""
    def __init__(self, lines):
        self.events = Counter()
        self.histories = Counter()
        for line in lines:
            text = "^" * 4 + normalise(line) + "$"
            for n in range(5):
                self.events.update(text[i-n:i+1] for i in range(4, len(text)))
                self.histories.update(text[i-n:i] for i in range(4, len(text)))
        if not self.events:
            raise ValueError("Empty Portuguese corpus")

    def score(self, phrase):
        text = "^" * 4 + normalise(phrase) + "$"
        value = 0.
        for i in range(4, len(text)):
            probability = 1 / 64
            for n in range(5):
                probability = ((self.events[text[i-n:i+1]] + 5 * probability)
                               / (self.histories[text[i-n:i]] + 5))
            value += math.log(probability)
        return value / (len(text)-4)

    def choose(self, original, alternatives):
        def protected(text):
            return [fold(word) for word in text.split() if fold(word) in PROTECTED or not word.isalpha()]

        choice = original
        best = self.score(original)
        for candidate, gap in alternatives:
            if not candidate or not 0 <= gap < 1.2 or protected(candidate) != protected(original):
                continue
            # Mean log probability avoids a systematic preference for short strings.
            score = self.score(candidate) - gap / max(1, len(original.split()))
            if score > best:
                best, choice = score, candidate
        return choice
