import os, sys, resource, signal, subprocess, json
from pathlib import Path

app = Path(__file__).resolve().parent
venv = app.parent / "env"
written = sys.argv[1:] in (["--texto"], ["--wav"], ["--vivo"])
if not written and sys.argv[1:] not in ([], ["--check"]):
    raise PermissionError()
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))


def run(tmp):
    cmd = [
        str(venv / "bin/python"),
        "-I",
        "-B",
        "-u",
        "-S",
        str(venv / "boot.py"),
        str(app / ("texto.py" if written else "piloto.py")),
        *sys.argv[1:],
    ]
    p = subprocess.Popen(
        cmd,
        cwd=tmp,
        stdin=None if written else subprocess.DEVNULL,
        stdout=None if written else subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        text=True,
    )

    def cancel(*_):
        raise KeyboardInterrupt()

    signal.signal(signal.SIGTERM, cancel)
    try:
        if written:
            if p.wait(timeout=1800):
                raise SystemExit(
                    "Entrada no válida o motor no disponible. Revisa el formato y la duración."
                )
            return {}
        result, _ = p.communicate(timeout=300)
        if p.returncode:
            raise SystemExit(p.returncode)
        return json.loads(result)
    finally:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        p.wait()


result = run(os.environ["TMPDIR"])
if not written:
    print(json.dumps(result))
