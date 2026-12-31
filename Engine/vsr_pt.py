"""Video-only inference for Yeo et al., ICASSP 2024, mTEDx + VoxCeleb2 + AVSpeech (pt).

Independent PyTorch implementation. Parameter names mirror the published
checkpoint. No fairseq, training code, audio stream or network access.
"""
import math

import cv2
import numpy as np
import torch
from torch import nn
import torch.nn.functional as F
from safetensors.torch import load_file

DIM, HEADS, WIDTH = 768, 12, 64
BLANK, UNKNOWN, EOS = 0, 1, 1002


def mouth_input(lips, side=88):
    """Select the field of view while preserving the network's input size."""
    if side not in (76, 88, 96) or lips.ndim != 3 or lips.shape[1:] != (96, 96):
        raise ValueError("Invalid VSR crop")
    edge = (96 - side) // 2
    region = lips[:, edge:edge+side, edge:edge+side]
    if side == 88:
        return region.copy()
    return np.stack([cv2.resize(f, (88, 88), interpolation=cv2.INTER_LINEAR) for f in region])


def symbols(path):
    pieces = ["<blank>"]
    for row in path.read_text(encoding="utf-8").splitlines():
        piece, index = row.rsplit(" ", 1)
        if int(index) != len(pieces) or not piece:
            raise ValueError("Invalid VSR token index")
        pieces.append(piece)
    if len(pieces) != EOS or pieces[UNKNOWN] != "<unk>":
        raise ValueError("Unexpected VSR vocabulary")
    return pieces + ["<eos>"]


def positions(indices):
    frequencies = torch.exp(torch.arange(0, DIM, 2) * (-math.log(10000) / DIM))
    angles = indices[:, None] * frequencies
    return torch.stack((angles.sin(), angles.cos()), dim=-1).flatten(1)


def norm():
    return nn.LayerNorm(DIM, eps=1e-12)


class Block(nn.Module):
    def __init__(self, source, target):
        super().__init__()
        stride = 1 if source == target else 2
        self.conv1 = nn.Conv2d(source, target, 3, stride, 1, bias=False)
        self.bn1 = nn.BatchNorm2d(target)
        self.conv2 = nn.Conv2d(target, target, 3, padding=1, bias=False)
        self.bn2 = nn.BatchNorm2d(target)
        self.downsample = nn.Identity() if stride == 1 else nn.Sequential(
            nn.Conv2d(source, target, 1, stride, bias=False), nn.BatchNorm2d(target))

    def forward(self, x):
        y = F.silu(self.bn1(self.conv1(x)))
        return F.silu(self.bn2(self.conv2(y)) + self.downsample(x))


class Frontend(nn.Module):
    def __init__(self):
        super().__init__()
        self.frontend3D = nn.Sequential(
            nn.Conv3d(1, 64, (5, 7, 7), (1, 2, 2), (2, 3, 3), bias=False),
            nn.BatchNorm3d(64), nn.SiLU(), nn.MaxPool3d((1, 3, 3), (1, 2, 2), (0, 1, 1)))
        self.trunk = nn.Sequential()
        source = 64
        for i, size in enumerate((64, 128, 256, 512), 1):
            self.trunk.add_module(f"layer{i}", nn.Sequential(Block(source, size), Block(size, size)))
            source = size

    def forward(self, x):
        # Equivalent to the temporal convolution, using 2D kernels on Metal
        # (the pinned PyTorch version lacks native 3D convolution on MPS).
        kernel, bn, activation, _ = self.frontend3D
        windows = F.pad(x, (0, 0, 0, 0, 2, 2)).unfold(0, 5, 1).movedim(-1, 1)
        x = F.conv2d(windows, kernel.weight[:, 0], stride=2, padding=3)
        x = F.batch_norm(x, bn.running_mean, bn.running_var, bn.weight, bn.bias)
        x = F.max_pool2d(activation(x), 3, 2, 1)
        return self.trunk(x).mean((-2, -1)).unsqueeze(0)


class FeedForward(nn.Module):
    def __init__(self):
        super().__init__()
        self.w_1 = nn.Linear(DIM, 4 * DIM)
        self.w_2 = nn.Linear(4 * DIM, DIM)

    def forward(self, x):
        return self.w_2(F.relu(self.w_1(x)))


def heads(x):
    return x.reshape(x.shape[0], -1, HEADS, WIDTH).transpose(1, 2)


class Attention(nn.Module):
    def __init__(self, relative=False):
        super().__init__()
        self.linear_q = nn.Linear(DIM, DIM)
        self.linear_k = nn.Linear(DIM, DIM)
        self.linear_v = nn.Linear(DIM, DIM)
        self.linear_out = nn.Linear(DIM, DIM)
        if relative:
            self.pos_bias_u = nn.Parameter(torch.zeros(HEADS, WIDTH))
            self.pos_bias_v = nn.Parameter(torch.zeros(HEADS, WIDTH))
            self.linear_pos = nn.Linear(DIM, DIM, bias=False)

    def kv(self, x):
        return heads(self.linear_k(x)), heads(self.linear_v(x))

    def forward(self, x, kv, relative=None):
        q = heads(self.linear_q(x))
        k, v = kv
        if relative is None:
            result = F.scaled_dot_product_attention(q, k, v)
        else:
            length = x.shape[1]
            p = heads(self.linear_pos(relative))
            content = (q + self.pos_bias_u[:, None]) @ k.transpose(-2, -1)
            offset = (q + self.pos_bias_v[:, None]) @ p.transpose(-2, -1)
            # Row i starts at column T-1-i in a table of 2T-1 offsets.
            shifted = F.pad(offset, (1, 0)).flatten(2)[:, :, length:].reshape_as(offset)
            scores = (content + shifted[..., :length]) / math.sqrt(WIDTH)
            result = scores.softmax(-1) @ v
        return self.linear_out(result.transpose(1, 2).reshape_as(x))


class Convolution(nn.Module):
    def __init__(self):
        super().__init__()
        self.pointwise_cov1 = nn.Conv1d(DIM, 2 * DIM, 1)
        self.depthwise_conv = nn.Conv1d(DIM, DIM, 31, padding=15, groups=DIM)
        self.norm = nn.BatchNorm1d(DIM)
        self.pointwise_cov2 = nn.Conv1d(DIM, DIM, 1)

    def forward(self, x):
        x = F.glu(self.pointwise_cov1(x.transpose(1, 2)), dim=1)
        return self.pointwise_cov2(F.silu(self.norm(self.depthwise_conv(x)))).transpose(1, 2)


class Conformer(nn.Module):
    def __init__(self):
        super().__init__()
        self.norm_ff_macaron, self.norm_ff, self.norm_final = norm(), norm(), norm()
        self.norm_mha, self.norm_conv = norm(), norm()
        self.feed_forward_macaron, self.feed_forward = FeedForward(), FeedForward()
        self.self_attn = Attention(relative=True)
        self.conv_module = Convolution()

    def forward(self, x, relative):
        x = x + 0.5 * self.feed_forward_macaron(self.norm_ff_macaron(x))
        y = self.norm_mha(x)
        x = x + self.self_attn(y, self.self_attn.kv(y), relative)
        x = x + self.conv_module(self.norm_conv(x))
        return self.norm_final(x + 0.5 * self.feed_forward(self.norm_ff(x)))


class Encoder(nn.Module):
    def __init__(self):
        super().__init__()
        self.frontend = Frontend()
        self.embed = nn.Sequential(nn.Linear(512, DIM))
        self.encoders = nn.ModuleList(Conformer() for _ in range(12))
        self.after_norm = norm()

    def forward(self, lips):
        length = len(lips)
        x = self.embed(self.frontend(lips)) * math.sqrt(DIM)
        relative = positions(torch.arange(length - 1, -length, -1)).unsqueeze(0).to(x)
        for layer in self.encoders:
            x = layer(x, relative)
        return self.after_norm(x)


class DecoderLayer(nn.Module):
    def __init__(self):
        super().__init__()
        self.norm1, self.norm2, self.norm3 = norm(), norm(), norm()
        self.self_attn, self.src_attn = Attention(), Attention()
        self.feed_forward = FeedForward()

    def forward(self, x, cross, previous):
        y = self.norm1(x)
        kv = self.self_attn.kv(y)
        if previous is not None:
            kv = tuple(torch.cat(pair, dim=2) for pair in zip(previous, kv))
        x = x + self.self_attn(y, kv)
        x = x + self.src_attn(self.norm2(x), cross)
        return x + self.feed_forward(self.norm3(x)), kv


class Decoder(nn.Module):
    def __init__(self):
        super().__init__()
        self.embed = nn.Sequential(nn.Embedding(EOS + 1, DIM))
        self.decoders = nn.ModuleList(DecoderLayer() for _ in range(6))
        self.after_norm = norm()
        self.output_layer = nn.Linear(DIM, EOS + 1)

    def step(self, tokens, position, cross, cache):
        x = self.embed(tokens[:, None]) * math.sqrt(DIM) + position
        for i, layer in enumerate(self.decoders):
            x, cache[i] = layer(x, cross[i], cache[i])
        return self.output_layer(self.after_norm(x[:, 0])).log_softmax(-1)


class Reader(nn.Module):
    def __init__(self):
        super().__init__()
        self.encoder = Encoder()
        self.decoder = Decoder()
        self.ctc = nn.Module()
        self.ctc.ctc_lo = nn.Linear(DIM, EOS + 1)
        self.device = "cpu"

    def encode(self, lips, face, side=88):
        x = torch.from_numpy(mouth_input(lips, side)).float()
        return self.encoder(((x / 255 - 0.421) / 0.165).to(self.device))

    def decode(self, enc, cancelled, beam, alternatives=None, quality=None):
        def render(ids):
            return "".join(self.symbols[i] for i in ids).replace("▁", " ").strip()

        finished = []
        ctc = self.ctc.ctc_lo(enc[0]).log_softmax(-1).numpy()
        decoder = self.decoder
        cross = [layer.src_attn.kv(enc) for layer in decoder.decoders]
        cache = [None] * len(cross)
        limit = min(150, len(ctc) // 2 + 8)
        table = positions(torch.arange(limit))
        paths = [[EOS]]
        scores = torch.zeros(1)
        best = -math.inf
        transcript = []
        # State for the empty prefix: only a sequence of blanks is possible.
        state = np.full((2, len(ctc), 1), -np.inf)
        state[0, :, 0] = np.cumsum(ctc[:, BLANK])
        for step, position in enumerate(table):
            if cancelled():
                return ""
            last = torch.tensor([path[-1] for path in paths])
            logp = decoder.step(last, position, cross, cache)
            logp[:, :2] = -math.inf
            # End-of-sentence requires the exact prefix, with no trailing labels.
            final = 0.9 * (scores + logp[:, EOS]) + 0.1 * torch.from_numpy(np.logaddexp(*state[:, -1]))
            candidates, ids = logp[:, :EOS].topk(2 * beam)
            attention = scores[:, None] + candidates
            prefix, updated = extend_ctc(ctc, state, last.numpy(), ids.numpy(), step)
            joint = 0.9 * attention + 0.1 * torch.from_numpy(prefix)
            values, order = joint.flatten().topk(beam)
            # A low-scoring early EOS must not win merely because every
            # longer sequence multiplies more probabilities.
            value, index = final.max(0)
            if value >= values[-1] and value.item() > best:
                best, transcript = value.item(), paths[index][1:]
            if alternatives is not None:
                for path, score in zip(paths, final.tolist()):
                    if math.isfinite(score) and score >= best - 1.2 and score >= values[-1].item():
                        finished.append((score, path[1:]))
            if values[0].item() <= best:
                break
            parents = order // ids.shape[1]
            paths = [paths[p] + [t] for p, t in zip(parents.tolist(), ids.flatten()[order].tolist())]
            scores = attention.flatten()[order]
            state = updated[:, :, order.numpy()]
            cache = [tuple(a.index_select(0, parents) for a in pair) for pair in cache]
        if cancelled():
            return ""
        if alternatives is not None:
            alternatives.extend((render(ids), best - score) for score, ids in finished
                                if score >= best - 1.2 and ids != transcript)
        if quality is not None:
            # Mean joint log score per emitted token (including end-of-sentence).
            quality.append(best / (len(transcript) + 1))
        return render(transcript)


def extend_ctc(logp, state, last, ids, step):
    """Log probabilities of prefixes extended by one label, across all beams.

    state[0] ends in a blank, state[1] in the previous label. Repeated
    labels must be separated by a blank. Sum over first arrival times.
    """
    labels = ids.ravel()
    blank, nonblank = state
    parent = np.where(ids == last[:, None], blank[:, :, None],
                      np.logaddexp(blank, nonblank)[:, :, None]).reshape(len(logp), -1)
    entry = np.empty_like(parent)
    entry[0] = 0 if step == 0 else -np.inf
    entry[1:] = parent[:-1]
    emissions = logp[:, labels]
    prefix = np.logaddexp.reduce(entry + emissions, axis=0)
    updated = np.full((2, len(logp), len(labels)), -np.inf)
    b, n = updated
    for t in range(step, len(logp)):
        b[t] = np.logaddexp(b[t-1], n[t-1]) + logp[t, BLANK]
        n[t] = np.logaddexp(entry[t], n[t-1]) + emissions[t]
    return prefix.reshape(ids.shape), updated


def load(folder):
    pieces = symbols(folder / "dict.wrd.txt")
    with torch.device("meta"):
        model = Reader()
    model.load_state_dict(load_file(str(folder / "reader.safetensors")), strict=True, assign=True)
    model.symbols = pieces
    return model.eval()
