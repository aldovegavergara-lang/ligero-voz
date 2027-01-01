"""Silero 16 kHz, 512 samples plus 64 of context. Local float32 weights."""

import numpy as np
from pathlib import Path


def load():
    with Path(__file__).with_name("vad.bin").open("rb") as f:

        def take(*shape):
            return np.frombuffer(f.read(4 * int(np.prod(shape))), "<f4").reshape(shape)

        basis = take(258, 256)
        blocks = [
            (take(o, i * 3), take(o, 1), s)
            for i, o, s in [(129, 128, 1), (128, 64, 2), (64, 64, 2), (64, 128, 1)]
        ]
        weights = take(512, 128), take(512, 128), take(512) + take(512), take(128), take(1)
        if f.read(1):
            raise ValueError("unexpected weights")
        return basis, blocks, weights


basis, blocks, (wi, wh, bias, head, b) = load()


def sigmoid(x):
    return 1 / (1 + np.exp(-np.clip(x, -70, 70)))


def infer(data, state):
    x = np.concatenate((data, data[-2:-66:-1]))
    windows = np.stack([x[j : j + 256] for j in range(0, 385, 128)])
    a = basis @ windows.T
    x = np.sqrt(a[:129] ** 2 + a[129:] ** 2)
    for w, offset, stride in blocks:
        wide = np.zeros((x.shape[0], x.shape[1] + 2), dtype=x.dtype)
        wide[:, 1:-1] = x
        frames = np.stack([wide[:, j : j + 3].ravel() for j in range(0, x.shape[1], stride)])
        x = np.maximum(w @ frames.T + offset, 0)
    h, c = state[:, 0]
    i, f, g, o = np.split(wi @ x[:, 0] + wh @ h + bias, 4)
    c = sigmoid(f) * c + sigmoid(i) * np.tanh(g)
    h = sigmoid(o) * np.tanh(c)
    return sigmoid(head @ np.maximum(h, 0) + b), np.stack([h, c])[:, None, :]
