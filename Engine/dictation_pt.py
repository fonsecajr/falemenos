"""Local PT dictation hints. Only the active list is sent for a single hold."""
import math
import torch
from torch.nn import functional as F

from context_pt import PROTECTED, fold
from personal_pt import tokenize

# Experimental costs per token, not probabilities or measured speaker accuracy.
MAX_COST = 2.1
MIN_GAP = .42


def costs(log_probs, phrases):
    """Compare full CTC alignments against the best unconstrained frame path."""
    frames, _ = log_probs.shape
    lengths = [len(ids) for ids in phrases]
    if not frames or not lengths or not min(lengths):
        raise ValueError("São necessários quadros e frases válidas.")
    targets = torch.tensor([token for ids in phrases for token in ids])
    loss = F.ctc_loss(log_probs[:, None].expand(frames, len(phrases), -1),
                      targets, [frames] * len(phrases), lengths, blank=0, reduction="none")
    peaks = log_probs.amax(dim=1)
    if not peaks.isfinite().all() or peaks.exp().mean() < .15:
        return torch.full_like(loss, torch.inf)
    # Cap the length discount so one incompatible token (e.g. a missing
    # negation) cannot disappear into the average of a long sentence.
    return (loss + peaks.sum()) / torch.tensor(lengths).clamp(max=4)


def select(scores, max_cost=MAX_COST, min_gap=MIN_GAP):
    if not scores.numel() or scores.isnan().any():
        return None
    values, order = scores.sort()
    if not values[0].isfinite() or values[0] > max_cost:
        return None
    if len(values) > 1 and values[1] - values[0] <= min_gap:
        return None
    return order[0].item()


def words(text):
    return tuple(fold(w) for w in text.split())


class Dictation:
    def __init__(self, config, symbols):
        favorites = config["favorites"]
        terms = config["vocabulary"]
        self.strict = config["strict"]
        if type(self.strict) is not bool or (favorites and terms):
            raise ValueError("Invalid dictation mode")
        for lines in (favorites, terms):
            if not isinstance(lines, list) or len(lines) > 50 or any(
                    not isinstance(s, str) or not 1 <= len(s) <= 120 or not s.strip()
                    or not s.isprintable() or any(c.isdigit() for c in s) for s in lines):
                raise ValueError("Invalid personal list")
        self.favorites = favorites
        self.targets = [tokenize(s, symbols) for s in favorites]
        if not all(self.targets) or len(set(map(tuple, self.targets))) != len(self.targets):
            raise ValueError("Invalid favorite")
        self.terms = [words(term) for term in terms]

    @property
    def guarded(self):
        return bool(self.favorites) or self.strict

    def match(self, logits):
        if not 8 <= len(logits) <= 300:
            return ""
        index = select(costs(logits.log_softmax(-1), self.targets))
        return "" if index is None else self.favorites[index]

    def hits(self, tokens):
        # Score complete terms only. A substring like "ana" in "semana" never counts.
        return sum(any(tokens[i:i+len(term)] == term for i in range(len(tokens)-len(term)+1))
                   for term in self.terms)

    def contains_term(self, text):
        return self.hits(words(text)) > 0

    def refine(self, text, alternatives):
        """Only promote a near-tied decoder output with stronger vocabulary support."""
        source = words(text)
        original_hits = self.hits(source)
        choice, score = text, 0.
        for candidate, gap in alternatives:
            if not candidate or not math.isfinite(gap) or not 0 <= gap < 1.2:
                continue
            other = words(candidate)
            if other == source:
                continue
            protected = [w for w in source if w in PROTECTED] != [w for w in other if w in PROTECTED]
            if self.strict and (gap < .18 or (protected and gap < .8)):
                return ""
            if protected or not self.terms or len(other) != len(source):
                continue
            gain = self.hits(other) - original_hits
            if gain > 0 and gap < .65 and sum(a != b for a, b in zip(source, other)) == 1:
                if .65 - gap > score:
                    choice, score = candidate, .65 - gap
        return choice
