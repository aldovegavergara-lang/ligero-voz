from enum import Enum, auto
import numpy as np
from vad import infer


class VADState(Enum):
    QUIET = auto()
    STARTING = auto()
    SPEAKING = auto()
    STOPPING = auto()


# Two K-weighting filters, one 32 ms input block at 16 kHz, reset per frame.
impulse = np.zeros(512)
impulse[0] = 1
for a, b in [
    (
        [1, -1.1071392365035588, 0.3972624582962044],
        [1.444233908713844, -1.839542987741787, 0.685432300820589],
    ),
    (
        [1, -1.9703753578723906, 0.9705947627276879],
        [0.9852425301500196, -1.9704850603000392, 0.9852425301500196],
    ),
]:
    impulse = np.convolve(impulse, b)[:512]
    for i in range(1, 512):
        impulse[i] -= a[1] * impulse[i - 1] + (a[2] * impulse[i - 2] if i > 1 else 0)


class analyzer:
    def __init__(self):
        self.state = np.zeros((2, 1, 128), np.float32)
        self.tail = np.zeros(64, np.float32)

        self.level = self.yes = self.no = 0
        self.active = False

    def analyze_audio(self, frame):
        x = np.frombuffer(frame, "<i2")
        filtered = np.convolve(x, impulse)[: len(x)]
        loudness = -0.691 + 10 * np.log10(max(1e-12, np.mean(filtered**2)))
        self.level += 0.2 * (np.clip((loudness + 20) / 100, 0, 1) - self.level)
        data = np.concatenate((self.tail, x.astype(np.float32) / 32768))
        self.tail = data[-64:]
        prob, self.state = infer(data, self.state)
        if prob.item() >= 0.55 and self.level >= 0.35:
            self.no = 0
            self.yes += 1
            if self.yes >= 2:
                self.active = True
            return VADState.SPEAKING if self.active else VADState.STARTING
        self.yes = 0
        self.no += 1
        if self.no >= 19:
            self.active = False
        return VADState.STOPPING if self.active else VADState.QUIET

    def cleanup(self):
        self.state.fill(0)
