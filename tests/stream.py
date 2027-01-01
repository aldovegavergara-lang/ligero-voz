"""Smoke-test the installed engine with a synthetic 16 kHz mono WAV, without devices."""
import base64
import json
import signal
import struct
import subprocess
import sys
import wave
from pathlib import Path

signal.alarm(150)
with wave.open(sys.argv[2]) as audio:
    assert audio.getparams()[:3] == (1, 2, 16000)
    pcm = audio.readframes(464001)
    assert 2048 <= len(pcm) <= 928000

with subprocess.Popen(
    [Path(sys.argv[1]).resolve() / "iniciar", "--vivo"],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE,
) as engine:
    assert json.loads(engine.stdout.readline())["ready"]
    for command in (b"0", b"D", b"1"):
        engine.stdin.write(struct.pack("<I", len(pcm) | (1 << 29)) + pcm)
        engine.stdin.flush()
        blocks = 0
        drained = False
        while True:
            row = json.loads(engine.stdout.readline())
            assert "error" not in row
            if row.get("done"):
                break
            assert not drained
            if row.get("drained"):
                drained = True
            else:
                assert row["segment"]
                chunk = base64.b64decode(row["pcm"], validate=True)
                assert 0 < len(chunk) <= 7680 and len(chunk) % 2 == 0
                blocks += 1
            engine.stdin.write(command)
            engine.stdin.flush()
        assert blocks and drained == (command == b"1")
        assert command == b"1" or blocks == 1
    engine.stdin.close()
    assert engine.wait(timeout=10) == 0
print("Stop, discard and complete playback passed.")
