"""Build an offline kit from a clean Git checkout and verified local inputs."""
import argparse
import hashlib
import json
import os
import subprocess
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KIT = "ligero-voz"


def build(runtime, models, output):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT)

    if git("status", "--porcelain", "--untracked-files=no"):
        raise ValueError("Commit or restore tracked changes first")
    checksum, name = (ROOT / "tools/runtime.sha256").read_text().split()
    payload = [(name, runtime, checksum)]
    for item in json.loads((ROOT / "tools/models.json").read_text()):
        rel = item["file"]
        payload.append(("modelos/" + rel, models / rel, item["sha256"]))
    for _, path, expected in payload:
        if not path.is_file() or path.absolute() != path.resolve():
            raise ValueError("Use direct, absolute regular file paths")
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                raise ValueError("Unexpected digest for " + path.name)
    os.umask(0o077)
    with tarfile.open(output, "x", format=tarfile.USTAR_FORMAT) as kit:
        def add(rel, path, mode):
            if path.is_symlink() or not path.is_file():
                raise ValueError(rel)
            entry = tarfile.TarInfo(KIT + "/" + rel)
            entry.size = path.stat().st_size
            entry.mode = mode
            with path.open("rb") as data:
                kit.addfile(entry, data)

        for record in git("ls-tree", "-rz", "HEAD").split(b"\0")[:-1]:
            meta, rel = record.decode().split("\t", 1)
            if not meta.startswith(("100644 blob ", "100755 blob ")):
                raise ValueError(rel)
            add(rel, ROOT / rel, 0o700 if meta.startswith("100755") else 0o600)
        for rel, path, _ in payload:
            add(rel, path, 0o600)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("runtime", "models", "output"):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    build(args.runtime, args.models, args.output)
