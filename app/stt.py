"""Short, fixed-language utterances using local CTranslate2 tensors only."""

import base64, sys, json
from pathlib import Path
import numpy as np
from ctranslate2._ext import StorageView, Whisper
from tokenizers import Tokenizer as Native
from faster_whisper.tokenizer import Tokenizer
from faster_whisper.feature_extractor import FeatureExtractor


class Local:
    def __init__(self):
        folder = Path(__file__).parent / "small"
        self.model = Whisper(
            str(folder), device="cpu", compute_type="int8", intra_threads=3, inter_threads=1
        )
        vocab = Native.from_file(str(Path(__file__).parent / "base/tokenizer.json"))
        self.tk = Tokenizer(vocab, True, task="transcribe", language="es")
        self.extract = FeatureExtractor()
        t = self.tk
        self.prompt = (
            [t.sot_prev]
            + t.encode(" Conversación en español. ¿Cómo estás?")
            + t.sot_sequence
            + [t.no_timestamps]
        )
        self.skip = sorted(
            set(
                list(t.non_speech_tokens)
                + [t.transcribe, t.translate, t.sot, t.sot_prev, t.sot_lm, t.no_speech]
            )
        )

    def run(self, x):
        mel = self.extract(x)
        # Ten-second minimum, then two-second steps with room for trailing silence.
        frames = min(3000, max(1000, ((mel.shape[1] + 399) // 200) * 200))
        mel = np.pad(mel, ((0, 0), (0, frames - mel.shape[1])))
        state = self.model.encode(StorageView.from_array(np.ascontiguousarray(mel[None, :, :])))
        result = self.model.generate(
            state,
            [self.prompt],
            beam_size=1,
            max_length=448,
            suppress_tokens=self.skip,
            max_initial_timestamp_index=50,
        )[0]
        ids = result.sequences_ids[0]
        return dict(text=self.tk.decode(ids).strip())


if __name__ == "__main__":
    model = Local()
    print('{"ready":true}', flush=True)
    for line in sys.stdin:
        req = json.loads(line)
        data = base64.b64decode(req["audio"], validate=True)
        if not 0 < len(data) <= 32000 * 29:
            raise ValueError("Duración no admitida")
        print(
            json.dumps(model.run(np.frombuffer(data, "<i2").astype(np.float32) / 32768)),
            flush=True,
        )
