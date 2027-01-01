"""Build a fresh local installation. All inputs must already exist on disk."""

import argparse
import hashlib
import json
import os
import platform
import runpy
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
SOURCE = TOOLS.parent
ORIGINALS = {
    "qwen": "5fb9acd0246866381cf8c5c354c6db1019f6498eec4ccb4f5edcc71ffeacb2db",
    "voice": "c4988ff376692f2ab1e85b17350755b08f16e49c0b5f0de8b271efa9abd71de7",
}


def digest(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Se requiere un archivo regular local: {path.name}")
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def prune(source, destination, family):
    # The layout contains shapes and offsets, never tensor values.
    layout = (TOOLS / (family + "-layout.json")).read_bytes()
    wanted = json.loads(layout)
    entries = [(v["data_offsets"][0], k) for k, v in wanted.items() if k != "__metadata__"]
    with source.open("rb") as src, destination.open("xb") as dst:
        size = int.from_bytes(src.read(8), "little")
        if not 0 < size <= 16_000_000:
            raise ValueError("Cabecera inválida")
        catalog = json.loads(src.read(size))
        dst.write(len(layout).to_bytes(8, "little"))
        dst.write(layout)
        for start, key in sorted(entries):
            original, target = catalog[key], wanted[key]
            if any(original[k] != target[k] for k in ("shape", "dtype")):
                raise ValueError(key)
            lo, hi = original["data_offsets"]
            remaining = hi - lo
            if (
                dst.tell() != 8 + len(layout) + start
                or remaining != target["data_offsets"][1] - start
            ):
                raise ValueError("Distribución inesperada")
            src.seek(8 + size + lo)
            while remaining:
                chunk = src.read(min(remaining, 4 * 1024 * 1024))
                if not chunk:
                    raise EOFError(key)
                dst.write(chunk)
                remaining -= len(chunk)


def models(folder, app):
    for entry in json.loads((TOOLS / "models.json").read_text()):
        rel, expected = entry["file"], entry["sha256"]
        family, name = rel.split("/")
        src = folder / rel
        if rel == "qwen/config.json":
            src = TOOLS / "qwen-text.json"
        if rel == "base/tokenizer.json" and not src.exists():
            src = folder / "small/tokenizer.json"
        dst = app / rel
        dst.parent.mkdir(exist_ok=True)
        actual = digest(src)
        if actual == expected:
            shutil.copyfile(src, dst)
        elif name == "model.safetensors" and actual == ORIGINALS[family]:
            prune(src, dst, family)
        else:
            raise ValueError("Revisión de modelo desconocida: " + rel)
        if digest(dst) != expected:
            raise ValueError("Falló la verificación final de " + rel)


def generate_caller(app):
    """Create synthetic input locally with the preinstalled macOS voice."""
    import array
    import tempfile
    import wave

    folder = app / "fixtures"
    folder.mkdir()
    prompts = json.loads((app / "guion.json").read_text()) + ["Un momento, por favor."]
    with tempfile.TemporaryDirectory(dir="/private/tmp") as tmp:
        for index, prompt in enumerate(prompts):
            wav = Path(tmp) / f"{index}.wav"
            subprocess.run(
                [
                    "/usr/bin/sandbox-exec",
                    "-p",
                    "(version 1)(allow default)(deny network*)",
                    "/usr/bin/say",
                    "-v",
                    "Paulina",
                    "-o",
                    wav,
                    "--data-format=LEI16@16000",
                    prompt,
                ],
                env={"PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"},
                check=True,
                timeout=25,
            )
            with wave.open(str(wav), "rb") as stream:
                if (
                    stream.getparams()[:3] != (1, 2, 16000)
                    or not 0 < stream.getnframes() <= 29 * 16000
                ):
                    raise ValueError("Formato inesperado de say")
                samples = array.array("h", stream.readframes(stream.getnframes()))
            last = next(i for i in range(len(samples) - 1, -1, -1) if abs(samples[i]) > 150)
            (folder / f"{index}.pcm").write_bytes(samples[: last + 102].tobytes())


def install(bundle, source, dest, paulina=False, hands_free=False):
    if (
        sys.version_info < (3, 12)
        or platform.system() != "Darwin"
        or platform.machine() != "arm64"
    ):
        raise SystemExit("Se requiere macOS arm64 y Python 3.12 o superior")
    if digest(bundle) != (TOOLS / "runtime.sha256").read_text().split()[0]:
        raise ValueError("El archivo del runtime no coincide con esta versión")
    os.umask(0o077)
    dest.mkdir(mode=0o700)
    try:
        with tarfile.open(bundle, "r:gz") as archive:
            for member in archive:
                if not member.isfile():
                    raise ValueError("Tipo inesperado")
                archive.extract(member, dest, filter="data")
        for name in ("iniciar", "runner.py", "sellar.py"):
            shutil.copyfile(SOURCE / name, dest / name)
        (dest / "native").mkdir()
        shutil.copyfile(SOURCE / "native/pre.c", dest / "native/pre.c")
        (dest / "audio").mkdir()
        app = dest / "app"
        app.mkdir()
        for f in (SOURCE / "app").glob("*.py"):
            shutil.copyfile(f, app / f.name)
        shutil.copyfile(SOURCE / "app/guion.json", app / "guion.json")
        for name in ("voz", "vad.bin"):
            (dest / name).rename(app / name)
        if hands_free:
            adapter = SOURCE / "native/rust/target/release/pocket-tts"
            if not adapter.is_file() or adapter.is_symlink():
                raise ValueError("Build the hands-free adapter first")
            shutil.copyfile(adapter, app / "voz")
            subprocess.run(["/usr/bin/codesign", "--verify", "--strict", app / "voz"], check=True)
        config = (SOURCE / "app/voz.yaml").read_text()
        voice = str(app / "voice")
        for name in ("model.safetensors", "tokenizer.json"):
            config = config.replace(
                "@VOICE@/" + name, json.dumps(voice + "/" + name, ensure_ascii=False)
            )
        (app / "voz.yaml").write_text(config)
        models(source, app)
        if paulina:
            generate_caller(app)
        for f in dest.rglob("*"):
            if f.is_symlink():
                raise ValueError("Enlace inesperado")
            f.chmod(0o700 if f.is_dir() or f.stat().st_mode & 0o111 else 0o600)
        for f in ["iniciar", "autorizar", "env/bin/python", "app/voz"]:
            (dest / f).chmod(0o700)
        seal = runpy.run_path(str(dest / "sellar.py"))
        contents = seal["inventory"]()
        manifest = json.dumps(contents, indent=2).encode()
        signature = hashlib.sha256(manifest).hexdigest()
        seal["build"](contents, signature)
        (dest / "manifest.json").write_bytes(manifest)
        subprocess.run([dest / "iniciar", "--check"], check=True, timeout=150)
        print("Instalación verificada. SHA-256 del manifiesto", signature)
    except BaseException:
        shutil.rmtree(dest)
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runtime", type=Path)
    parser.add_argument("modelos", type=Path)
    parser.add_argument("destino", type=Path, help="Directorio nuevo en un volumen local")
    parser.add_argument(
        "--paulina",
        action="store_true",
        help="Preparar el ensayo con Paulina instalada en macOS",
    )
    parser.add_argument("--hands-free", action="store_true", help="Use the locally built streaming adapter")
    args = parser.parse_args()
    if args.destino.is_symlink():
        parser.error("Destino no permitido")
    install(
        args.runtime, args.modelos.resolve(strict=True), args.destino.resolve(), args.paulina, args.hands_free
    )
