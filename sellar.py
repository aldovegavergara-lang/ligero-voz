"""Manual maintenance only. Authorize the exact manifest after reviewing changes."""

import json, hashlib, subprocess, os, tempfile
from pathlib import Path

root = Path(__file__).resolve().parent
app = root / "app"
venv = root / "env"


def inventory():
    items = {}
    for base in (
        app,
        venv / "lib",
        venv / "boot.py",
        venv / "bin",
        root / "runner.py",
        root / "iniciar",
    ):
        if base.is_symlink():
            raise PermissionError("Enlace no autorizado")
        for f in sorted(base.rglob("*")) if base.is_dir() else (base,):
            if f.is_symlink():
                raise PermissionError("Enlace no autorizado")
            if f.is_file():
                with f.open("rb") as stream:
                    items[str(f.relative_to(root))] = hashlib.file_digest(
                        stream, "sha256"
                    ).hexdigest()
    return items


def build(items, fingerprint, name="manifest.json"):
    import shutil

    with tempfile.TemporaryDirectory(dir=root) as builddir:
        b = Path(builddir)
        shutil.copyfile(root / "native/pre.c", b / "pre.c")
        checks = {k: v for k, v in items.items() if not k.startswith("app/")}
        checks[name] = fingerprint
        expected = {Path(k) for k in items if k.startswith("env/")}
        expected.update({d for k in list(expected) for d in k.parents if d != Path(".")})
        observed = {p.relative_to(root) for p in venv.rglob("*")} | {Path("env")}
        if observed != expected:
            raise PermissionError("Árbol no aprobado")
        with (b / "lista.h").open("w") as f:
            print("if(tree(%d))return 77;" % len(expected), file=f)
            for k, v in checks.items():
                if not all(c.isascii() and (c.isalnum() or c in "-_./") for c in k):
                    raise ValueError(k)
                print('if(check(%s,"%s"))return 77;' % (json.dumps(k), v), file=f)
        subprocess.run(
            ["/usr/bin/clang", "-Os", b / "pre.c", "-o", b / "previo"],
            check=True,
            env={"PATH": "/usr/bin:/bin"},
        )
        os.replace(b / "previo", root / "previo")


if __name__ == "__main__":
    os.umask(0o077)
    items = inventory()
    old = json.loads((root / "manifest.json").read_text())
    changed = [k for k in set(old) | set(items) if items.get(k) != old.get(k)]
    if not changed and subprocess.run([root / "previo"], cwd=root, check=False).returncode == 0:
        print("Sin cambios")
        raise SystemExit(0)
    data = json.dumps(items, indent=2).encode()
    fingerprint = hashlib.sha256(data).hexdigest()
    print("Archivos modificados", sorted(changed), "Huella", fingerprint, flush=True)
    subprocess.run(
        [root / "autorizar", "manifest", fingerprint],
        check=True,
        env={"PATH": "/usr/bin:/bin"},
        timeout=90,
    )
    if inventory() != items:
        raise PermissionError("El contenido cambió")
    with tempfile.NamedTemporaryFile(dir=root, delete=False) as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    try:
        build(items, fingerprint)
        os.replace(f.name, root / "manifest.json")
    finally:
        Path(f.name).unlink(missing_ok=True)
