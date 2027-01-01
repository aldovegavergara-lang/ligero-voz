"""Texto por stdin o WAV privado por nombre, siempre dentro del aislamiento."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
if sys.argv[1:] == ["--vivo"]:
    import vivo
    raise SystemExit(0)
from operaciones import calcular


def wav_local():
    import os, re, stat

    name = os.environ["VOZ_WAV"]
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,96}\.wav", name):
        raise ValueError()
    root = Path(__file__).resolve().parents[1] / "audio"
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    # Darwin O_NOFOLLOW_ANY. Rechaza también enlaces en directorios intermedios.
    directory = os.open(root, os.O_RDONLY | os.O_NONBLOCK | os.O_DIRECTORY | 0x20000000)
    try:
        d = os.fstat(directory)
        if (
            d.st_uid != os.getuid()
            or stat.S_IMODE(d.st_mode) != 0o700
            or d.st_dev != os.stat(__file__).st_dev
        ):
            raise PermissionError()
        source = os.stat(name, dir_fd=directory, follow_symlinks=False)
        if (
            not stat.S_ISREG(source.st_mode)
            or source.st_dev != d.st_dev
            or source.st_uid != d.st_uid
            or stat.S_IMODE(source.st_mode) not in (0o400, 0o600)
            or source.st_nlink != 1
            or source.st_flags & 0x40000000
            or not 44 + 2048 <= source.st_size <= 44 + 29 * 32000
        ):
            raise PermissionError()

        def identity(s):
            return (s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns, s.st_flags)

        with os.fdopen(os.open(name, flags, dir_fd=directory), "rb", buffering=0) as f:
            if identity(os.fstat(f.fileno())) != identity(source):
                raise PermissionError()
            data = f.read(source.st_size + 1)
            if len(data) != source.st_size or identity(os.fstat(f.fileno())) != identity(
                source
            ):
                raise PermissionError()
            return data
    finally:
        os.close(directory)


def pcm_canonico(raw):
    import struct

    size = len(raw) - 44
    if size % 2 or not 2048 <= size <= 29 * 32000:
        raise ValueError()
    # Cabecera única. El tamaño real fija ambas longitudes y excluye chunks extra.
    header = struct.pack(
        "<4sI8sIHHIIHH4sI",
        b"RIFF",
        size + 36,
        b"WAVEfmt ",
        16,
        1,
        1,
        16000,
        32000,
        2,
        16,
        b"data",
        size,
    )
    if raw[:44] != header:
        raise ValueError()
    return raw[44:]


def entradas():
    if sys.argv[1] == "--wav":
        data = pcm_canonico(wav_local())
        from detector import analyzer, VADState

        vad = analyzer()
        try:
            if not any(
                vad.analyze_audio(data[i : i + 1024]) is VADState.SPEAKING
                for i in range(0, len(data) - 1023, 1024)
            ):
                raise ValueError()
        finally:
            vad.cleanup()
        from stt import Local, np

        x = np.frombuffer(data, "<i2").astype(np.float32) / 32768
        a = Local().run(x)
        if not a["text"].strip():
            raise ValueError()
        yield a["text"]
        return
    if sys.stdin.isatty():
        print("Escribe tu pregunta. Usa /salir para terminar.", flush=True)
    for _ in range(24):
        line = sys.stdin.readline(514)
        if not line or line.strip() == "/salir":
            return
        if len(line.rstrip("\n")) > 512:
            raise ValueError()
        if line.strip():
            yield line.strip()
    if sys.stdin.isatty():
        print("Fin de la sesión de 24 turnos.")


# Evita cargar pesos para turnos resueltos por las reglas. Si hace falta el
# modelo, introduce primero esos turnos para conservar el mismo contexto.
from operaciones import recordar
import copy

pending = []
facts = {}
previous = None
reply = None
for i, text in enumerate(entradas()):
    q = dict(text=text, previous=previous, key=i, accept=i - 1, computed=calcular(text))
    if reply is None:
        candidate = copy.deepcopy(facts)
        direct = q["computed"] or recordar(text.replace("<|", "").replace("|>", ""), candidate)
        if direct:
            facts = candidate
            pending.append(q)
            previous = "text"
            print("".join(c for c in direct if c.isprintable()), flush=True)
            continue
        from lm import reply

        for earlier in pending:
            reply(earlier)
        pending.clear()
    result = reply(q)
    previous = result["end"]
    print("".join(c for c in result["text"] if c.isprintable()), flush=True)
