from pathlib import Path
import os, sys, json, subprocess, base64, threading, re, struct, contextlib
from time import perf_counter as now, sleep
from concurrent.futures import ThreadPoolExecutor

root = Path(__file__).resolve().parent
sys.path.insert(0, str(root))


def check():
    # A harmless test file just outside the sandbox stands in for unrelated user files.
    try:
        (root.parent / "runner.py").read_bytes()
    except PermissionError:
        pass
    else:
        raise RuntimeError("lectura externa permitida")
    if any(
        k
        for k in os.environ
        if k.endswith(("_API_KEY", "_TOKEN")) and not k.startswith("HF_HUB_DISABLE")
    ):
        raise RuntimeError("entorno")


check()
from detector import VADState, analyzer
from operaciones import calcular, num2words
import numpy as np


def proc(*cmd):
    return subprocess.Popen(
        cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=sys.stderr
    )


def ask(p, **kw):
    p.stdin.write(json.dumps(kw).encode() + b"\n")
    p.stdin.flush()
    return json.loads(p.stdout.readline())


locks = {}


def transcribe(p, data):
    with locks.setdefault(p, threading.Lock()):
        return ask(p, audio=base64.b64encode(data).decode())


def synth_input(voice, text, index):
    fixture = root / "fixtures" / f"{index}.pcm"
    if fixture.is_file():
        return fixture.read_bytes()
    # Generate a synthetic caller locally. Downsample 24 kHz to 16 kHz.
    raw = bytearray()
    pronto(voice, text, capture=raw)
    x = np.frombuffer(raw, "<i2")
    pcm = np.interp(np.arange(0, len(x) - 1, 1.5), np.arange(len(x)), x)
    return pcm.astype("<i2").tobytes()


def exact(p, n):
    x = p.stdout.read(n)
    if len(x) != n:
        raise RuntimeError("voz no disponible")
    return x


def pronto(p, text, live=None, capture=None):
    data = text.encode()
    if not 0 < len(data) <= 2048:
        raise ValueError("tamaño de texto")
    t = now()
    p.stdin.write(struct.pack("<I", len(data)) + data)
    p.stdin.flush()
    output = 0
    start = None
    while True:
        n = struct.unpack("<I", exact(p, 4))[0]
        if n == 0xFFFFFFFF:
            if live is None or not output:
                raise RuntimeError("cancelación inesperada")
            return now(), output
        if not n:
            if live is not None:
                raise RuntimeError("la síntesis terminó sin cancelarse")
            break
        if n > 480000 or output > 48000 * 60:
            raise ValueError("tamaño de audio")
        x = exact(p, n)
        if start is None:
            hits = np.flatnonzero(np.abs(np.frombuffer(x, "<i2").astype(int)) > 327)
            if not len(hits):
                continue
            x = x[max(0, int(hits[0]) - 240) * 2 :]
            start = now() - t + min(int(hits[0]), 240) / 24000
        if capture is not None:
            capture.extend(x)
        output += len(x)
        if live is not None:
            live.set()
    if start is None:
        raise RuntimeError("sin audio")
    return start, output


def shut(p):
    if p.poll() is None:
        p.stdin.close()
        try:
            p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()


def main():
    begin = now()
    with contextlib.ExitStack() as stack:

        def start(*args):
            p = proc(*args)
            stack.callback(shut, p)
            return p

        stt = start(
            sys.executable, "-I", "-B", "-u", "-S", root.parent / "env/boot.py", root / "stt.py"
        )
        l = start(
            sys.executable, "-I", "-B", "-u", "-S", root.parent / "env/boot.py", root / "lm.py"
        )
        voice = start(root / "voz", root / "voz.yaml", root / "voice/lola.safetensors")
        pool = stack.enter_context(ThreadPoolExecutor(max_workers=2))

        def warm_stt():
            if not json.loads(stt.stdout.readline())["ready"]:
                raise RuntimeError()
            transcribe(stt, bytes(32000))

        def warm_voice():
            if exact(voice, 2) != b"OK":
                raise RuntimeError()
            return pronto(voice, "Hola")

        speech = pool.submit(warm_stt)
        greeting = pool.submit(warm_voice)
        if not json.loads(l.stdout.readline())["ready"]:
            raise RuntimeError()
        speech.result()
        greeting.result()
        ready_s = round(now() - begin, 4)
        incoming = synth_input(voice, "Un momento, por favor.", 24)
        if not transcribe(stt, incoming)["text"]:
            raise RuntimeError("STT")
        if "--check" in sys.argv:
            a = ask(l, text="Mi color favorito es azul.", key="a", accept=None)
            b1 = ask(
                l, text="¿Cuál es mi color favorito?", previous=a["end"], key="b", accept="a"
            )
            if "azul" not in b1["text"].lower():
                raise RuntimeError("memoria")
            print(json.dumps({"check": True, "warm_s": ready_s}))
            return
        script = json.loads((root / "guion.json").read_text())
        prev = None
        accepted = None
        rows = []

        def prepare(path, previous, last, data):
            a = transcribe(stt, data)
            if f != path:
                return None
            text = a["text"]
            ready = now()
            with locks.setdefault(l, threading.Lock()):
                if f != path:
                    return None
                ans = ask(
                    l,
                    text=text,
                    previous=previous,
                    key=path,
                    accept=last,
                    computed=calcular(text),
                )
            return ready, ans

        # Full control and interrupted repetitions use the same input, voice and process.
        phrase = (
            "Voy a repasar los puntos de la reunión antes de empezar. "
            "Primero revisaremos la propuesta, luego veremos el presupuesto y al final "
            "dejaremos unos minutos para responder las preguntas de todos los asistentes."
        )
        _, control = pronto(voice, phrase)
        for i in range(24):
            v = analyzer()
            data = synth_input(voice, script[i], i)
            buf = data + bytes(32000)
            cnt = 0
            task = None
            f = None
            seq = 0
            cut = None
            audio = i in (2, 9, 13, 19)
            metrics = {}
            if audio:
                live = threading.Event()
                stream = pool.submit(pronto, voice, phrase, live)
                if not live.wait(5):
                    raise RuntimeError("sin audio en curso")
            clock = now()
            for j in range(1024, len(buf), 1024):
                sleep(max(0, clock + j / 32000 - now()))
                state = v.analyze_audio(buf[j - 1024 : j])
                if state == VADState.SPEAKING:
                    if audio and cut is None:
                        if stream.done():
                            raise RuntimeError("voz ya terminada")
                        cut = now()
                        voice.stdin.write(bytes(4))
                        voice.stdin.flush()
                    cnt = 0
                    task = None
                    f = None
                if state == VADState.STOPPING:
                    cnt += 1
                    if cnt == 3:
                        seq += 1
                        f = f"na{i}-{seq}.wav"
                        partial = buf[: j - 2048]
                        task = pool.submit(prepare, f, prev, accepted, partial)
                if task and state == VADState.QUIET:
                    break
            if audio:
                if cut is None:
                    raise RuntimeError("sin detección de voz para interrumpir")
                ack, partial_pcm = stream.result(timeout=3)
                if not (0 < partial_pcm < control and ack >= cut):
                    raise RuntimeError("interrupción no comprobada")
                metrics = dict(
                    vad_ms=round((cut - clock) * 1000, 2),
                    cancel_ms=round((ack - cut) * 1000, 2),
                    partial_samples=partial_pcm // 2,
                    control_samples=control // 2,
                )
            v.cleanup()
            assert task and j >= len(data) - 1024, (i, j, len(data))
            ready, ans = task.result()
            accepted = f
            prev = ans["end"]
            ready -= clock + len(data) / 32000
            msg = re.sub(r"\b\d+\b", lambda z: num2words(int(z[0])), ans["text"])
            elapsed = now() - clock - len(data) / 32000
            onset, whole = pronto(voice, msg)
            row = dict(
                turn=i + 1,
                attempts=seq,
                retry=False,
                cut_end=round(ack - clock, 3) if audio else None,
                stt=round(ready, 3),
                lm=round(ans["sec"], 3),
                delay=round(float(elapsed + onset), 3),
            )
            row.update(metrics, synthetic=msg)
            rows.append(row)
        # Replay the real last generated answer and interrupt with an independent spoken input.
        live = threading.Event()
        v = analyzer()
        stream = pool.submit(pronto, voice, msg, live)
        if not live.wait(5):
            raise RuntimeError("no empezó la respuesta")
        clock = now()
        for j in range(1024, len(incoming), 1024):
            sleep(max(0, clock + j / 32000 - now()))
            if v.analyze_audio(incoming[j - 1024 : j]) == VADState.SPEAKING:
                cut = now()
                voice.stdin.write(bytes(4))
                voice.stdin.flush()
                break
        else:
            raise RuntimeError("no se detectó la interrupción")
        ack, partial = stream.result(timeout=3)
        v.cleanup()
        if not (0 < partial < whole and ack >= cut):
            raise RuntimeError("no se verificó el corte")
        pronto(voice, "De acuerdo.")
        replay = dict(
            vad_ms=round(1000 * (cut - clock), 2),
            cancel_ms=round(1000 * (ack - cut), 2),
            partial_samples=partial // 2,
            control_samples=whole // 2,
        )
        print(json.dumps({"rows": rows, "warm_s": ready_s, "replay": replay}))


main()
