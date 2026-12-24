"""One supervised, bounded update of VSR-PT channel gains. No video or labels on disk."""
import unicodedata

import torch
from torch.nn import functional as F

DIM = 768
LIMIT = .15


def tokenize(text, symbols):
    # The published reader supplies pieces but no SentencePiece probabilities.
    # Find a shortest exact segmentation, never substitute an unknown token.
    pieces = {s: i for i, s in enumerate(symbols) if 2 <= i < len(symbols)-1}
    words = "".join(c if c.isalpha() else " " for c in unicodedata.normalize("NFC", text.lower())).split()
    if not words:
        return []
    longest = max(map(len, pieces))
    source = "▁" + "▁".join(words)
    paths = [[]] + [None] * len(source)
    for end in range(1, len(paths)):
        paths[end] = min((paths[i] + [pieces[source[i:end]]]
                          for i in range(max(0, end-longest), end)
                          if paths[i] is not None and source[i:end] in pieces), key=len, default=None)
    return paths[-1] or []


def fit_take(reader, encoded, prompt):
    """Fit only diagonal gains on frozen video features with a CTC objective."""
    ids = tokenize(prompt, reader.symbols)
    if not ids or not max(12, len(ids) + sum(a == b for a, b in zip(ids, ids[1:]))) <= encoded.shape[1] <= 300:
        return None
    head = reader.ctc.ctc_lo
    with torch.inference_mode(False), torch.enable_grad():
        frames = encoded.detach().clone().float()
        gain = torch.zeros(DIM, requires_grad=True)
        logits = F.linear(frames * (1 + gain), head.weight.detach().clone(), head.bias.detach())
        loss = F.ctc_loss(logits.log_softmax(-1).transpose(0, 1), torch.tensor(ids),
                          [frames.shape[1]], [len(ids)])
        grad, = torch.autograd.grad(loss, gain)
        if not torch.isfinite(grad).all() or grad.norm() < 1e-8:
            return None
        # Each of the six prompts gets an equal vote regardless of its duration.
        return (-.06 * grad / grad.square().mean().sqrt()).clamp(-LIMIT, LIMIT).tolist()


def profile(values):
    if values == []:
        return None
    delta = torch.tensor(values, dtype=torch.float32)
    if delta.shape != (DIM,) or not torch.isfinite(delta).all() or delta.abs().max() > LIMIT:
        raise ValueError("Invalid personal profile")
    return 1 + delta
