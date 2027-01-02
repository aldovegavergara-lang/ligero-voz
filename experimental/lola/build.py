"""Build the local prototype using independently verified offline dependencies."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess as sp
import sys


def digest(p):
    with open(p, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def run(*cmd, **kw):
    sp.run(cmd, check=True, **kw)


def configure(profiles, socket):
    rules = ""
    if socket:
        # This is the only optional IPC exception. Never accept sandbox syntax.
        if not re.fullmatch(rf"/private/tmp/codex-daemon-{os.getuid()}/[0-9a-f]{{64}}", socket):
            raise ValueError("Invalid local socket path")
        st = os.lstat(socket)
        if not stat.S_ISSOCK(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077:
            raise ValueError("Socket ownership or permissions")
        rules = f'(allow network-outbound (remote unix-socket (literal "{socket}")))'
    checks = ["#define LOLA_SOCKET_RULE " + json.dumps(rules)]
    paths = []
    for key, prefix in (("personal", "PERSONAL"), ("adaptive", "LOLA")):
        cfg = profiles[key]
        folder = Path(cfg["path"])
        if not folder.is_absolute() or folder.resolve(strict=True) != folder:
            raise ValueError("Expected a canonical absolute profile path")
        if any(ord(c) < 32 or c in '\\"' for c in str(folder)) or len(os.fsencode(folder)) >= 1000:
            raise ValueError("Unsupported profile path")
        st = folder.stat()
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o077:
            raise ValueError("Profile must be a private directory owned by this user")
        paths.append("#define " + key.upper() + " " + json.dumps(str(folder), ensure_ascii=False))
        for f, label in (("iniciar", "LAUNCH"), ("previo", "CHECK"), ("manifest.json", "MANIFEST")):
            path = folder / f
            st = path.lstat()
            if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022 or st.st_nlink != 1:
                raise ValueError("Untrusted profile file")
            if not re.fullmatch("[a-f0-9]{64}", cfg[f]) or digest(path) != cfg[f]:
                raise ValueError("Profile mismatch for " + key + " " + f)
            checks.append(f'#define {prefix}_{label} "{cfg[f]}"')
    Path("out/paths.h").write_text("\n".join(paths) + "\n")
    Path("out/trust.h").write_text("\n".join(checks) + "\n")
    root = json.dumps(profiles["adaptive"]["path"], ensure_ascii=False)
    Path("out/Root.swift").write_text(f'let modelRoot={root}\nlet socketPath="{socket}"\n')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tinyasr", type=Path, required=True)
    parser.add_argument("--profiles", type=Path, required=True)
    parser.add_argument("--codex-socket", default="")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--noise-probe", action="store_true")
    group.add_argument("--clarity-trial", action="store_true")
    args = parser.parse_args()
    if (args.noise_probe or args.clarity_trial) and args.codex_socket:
        parser.error("Acoustic trials are always offline")
    tiny = args.tinyasr.resolve(strict=True)
    profiles = json.loads(args.profiles.read_text())
    os.chdir(Path(__file__).resolve().parent)
    os.umask(0o077)
    os.environ["MACOSX_DEPLOYMENT_TARGET"] = "14.4"
    out = Path("out")
    out.mkdir(mode=0o700, exist_ok=False)
    configure(profiles, args.codex_socket)
    vad = Path(profiles["personal"]["path"]) / "app/vad.bin"
    if vad.resolve(strict=True) != vad or vad.is_symlink() or digest(vad) != "cfe2bb46ba2bfd575895340f2d63f62b0487b0d0feb0c81255541d286b6022fe":
        raise ValueError("Unexpected VAD")
    shutil.copyfile(vad, out / "vad.bin")
    run("cargo", "build", "--release", "--offline", "--locked", "--features", "c-api",
        "--lib", "--target-dir", out.resolve() / "rust", cwd=tiny)
    cc = ["clang", "-O3", "-Iout", "-Wno-deprecated-declarations"]
    for unit in ("echo", "silero", "bridge", "guard"):
        run(*cc, "-c", f"src/{unit}.c", "-o", out / (unit + ".o"))
    run(*cc, "-DSUPERVISOR", "src/bridge.c", "src/guard.c", "-o", out / "Engine")
    swift = ["swiftc", "-O", "-Xlinker", "-dead_strip", "-whole-module-optimization"]
    run(*swift, "-import-objc-header", tiny / "include/tinyasr.h", out / "rust/release/libtinyasr.a",
        "src/ASR/main.swift", "src/Framing.swift", out / "Root.swift", out / "guard.o",
        "-framework", "Accelerate", "-o", out / "Recognizer")
    with (out / "Hash.swift").open("w") as f:
        for binary in ("Engine", "Recognizer"):
            run("codesign", "-s", "-", "-f", "-o", "runtime", out / binary)
            print(f'let {binary.lower()}Digest="{digest(out / binary)}"', file=f)
    sources = sorted(Path("src").glob("*.swift")) + sorted(Path("src/Meeting").glob("*.swift"))
    if args.clarity_trial:
        swift.extend(["-D", "LOLA_CLARITY_TRIAL"])
    if args.noise_probe:
        sources.remove(Path("src/main.swift"))
        sources.append(Path("tests/noise/main.swift"))
        swift.extend(["-D", "TESTING"])
        run(*cc, "-c", "tests/noise/filter.c", "-o", out / "filter.o")
    run(*swift, *sources, out / "Root.swift", out / "Hash.swift",
        *sorted(out.glob("*.o")), "-framework", "Accelerate", "-o", out / "Lola")
    run(sys.executable, "-IB", "package.py", "probe" if args.noise_probe else "candidate")


if __name__ == "__main__":
    main()
