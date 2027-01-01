"""Trusted, owner-only launcher. No request from the speech model can enter this program."""

import os, sys, stat, json, resource
from pathlib import Path

root = Path(__file__).resolve().parent
app = root / "app"
venv = root / "env"
os.umask(0o077)
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
if any(k in sys.modules for k in ("_socket", "socket", "ssl", "_ssl", "_hashlib")):
    raise RuntimeError("Unexpected module")
for item in (root, app, venv):
    if item.stat().st_uid != os.getuid() or item.stat().st_mode & 0o077:
        raise PermissionError(item.name)
written = sys.argv[1:] in (["--texto"], ["--wav"], ["--vivo"])
if not written and sys.argv[1:] not in ([], ["--check"]):
    raise PermissionError("Solo se permite la prueba local.")
import ctypes as c
from concurrent.futures import ThreadPoolExecutor


# CC_SHA256_CTX as defined in the macOS SDK CommonCrypto/CommonDigest.h
class Context(c.Structure):
    _fields_ = [("count", c.c_uint32 * 2), ("hash", c.c_uint32 * 8), ("wbuf", c.c_uint32 * 16)]


cc = c.CDLL("/usr/lib/system/libcommonCrypto.dylib")
init, update, finish = cc.CC_SHA256_Init, cc.CC_SHA256_Update, cc.CC_SHA256_Final
init.argtypes = [c.POINTER(Context)]
update.argtypes = [c.POINTER(Context), c.c_void_p, c.c_uint32]
finish.argtypes = [c.c_void_p, c.POINTER(Context)]


def digest(f):
    ctx = Context()
    out = c.create_string_buffer(32)
    fd = os.open(f, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb", buffering=0) as stream:
        before = os.fstat(fd)
        if not stat.S_ISREG(before.st_mode) or init(c.byref(ctx)) != 1:
            raise RuntimeError("Archivo inválido")
        buf = c.create_string_buffer(min(before.st_size + 1, 1024 * 1024))
        while n := stream.readinto(buf):
            if update(c.byref(ctx), buf, n) != 1:
                raise RuntimeError("Error SHA-256")
        after = f.stat(follow_symlinks=False)
        if any(
            getattr(after, k) != getattr(before, k)
            for k in ("st_dev", "st_ino", "st_size", "st_mtime_ns", "st_ctime_ns")
        ):
            raise RuntimeError("Cambió el archivo")
        if finish(out, c.byref(ctx)) != 1:
            raise RuntimeError("Error SHA-256")
    return out.raw.hex()


def inventory():
    files = []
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
        for f in base.rglob("*") if base.is_dir() else (base,):
            if f.is_symlink():
                raise PermissionError("Enlace no autorizado")
            if not f.is_dir():
                files.append(f)
    files.sort(key=lambda f: -f.stat().st_size)
    items = {}
    with ThreadPoolExecutor(max_workers=3) as pool:
        large = []
        for f in files:
            if f.stat().st_size >= 8 * 1024**2:
                large.append((f, pool.submit(digest, f)))
            else:
                items[str(f.relative_to(root))] = digest(f)
        for f, future in large:
            items[str(f.relative_to(root))] = future.result()
    return items


from time import perf_counter

t0 = perf_counter()
if inventory() != json.loads((root / "manifest.json").read_text()):
    raise RuntimeError("Integridad del piloto no verificada")
verified = perf_counter() - t0


def quoted(x):
    return json.dumps(str(x))


def run(tmp):
    profile = """(version 1)
 (allow default) (deny mach-lookup) (import "system.sb")
 (allow sysctl-read process-fork) (allow signal (target self))
 (allow mach-lookup (global-name "com.apple.MTLCompilerService") (global-name "com.apple.MTLCompilerService.xpc") (global-name "com.apple.metalfe") (xpc-service-name-prefix "com.apple.MTL")) (allow iokit-open ipc-posix-shm* file-map-executable)
 (deny mach-lookup (global-name "com.apple.nsurlsessiond") (global-name "com.apple.nsurlsessiond_privileged") (global-name "com.apple.analyticsd") (global-name "com.apple.trustd") (global-name "com.apple.nehelper") (global-name "com.apple.networkd"))
 (deny mach-lookup (global-name "com.apple.analyticsd") (global-name "com.apple.analyticsd.messagetracer") (global-name "com.apple.diagnosticd") (global-name "com.apple.logd") (global-name "com.apple.logd.events") (global-name "com.apple.nsurlsessiond") (global-name "com.apple.nsurlsessiond_privileged") (global-name "com.apple.networkd") (global-name "com.apple.nehelper") (global-name "com.apple.trustd") (global-name "com.apple.securityd") (global-name "com.apple.cfpasteboard.daemon")) (deny network*)
 (deny file-read* file-write*)
 (deny mach-lookup (global-name "com.apple.securityd") (global-name "com.apple.cfpasteboard.daemon") (global-name "com.apple.security.agent"))
 (deny process-exec)
 (allow file-read* (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share") (subpath "/Library/Apple") (subpath "/Library/Preferences") (subpath "/private/var/db/timezone") (subpath "/private/etc") (subpath "/dev"))
 (allow file-read-metadata)
 (allow file-write-data (literal "/dev/null"))
 (allow file-read* (subpath APP) (subpath ENV))
 (allow file-read* file-write* (subpath TEMP))
 (allow process-exec (literal ENGINE) (literal VOICE))
 """
    for k, x in [
        ("ENGINE", venv / "bin/python"),
        ("APP", app),
        ("ENV", venv),
        ("TEMP", tmp),
        ("VOICE", app / "voz"),
    ]:
        profile = profile.replace(k, quoted(x))
    if written and sys.argv[1] != "--vivo":
        profile += (
            "\n(deny process-exec (literal "
            + quoted(app / "voz")
            + ")) (deny file-read* (subpath "
            + quoted(app / "voice")
            + "))"
        )
    if written:
        for folder in (
            ["fixtures", "base", "small"] if sys.argv[1] == "--texto" else ["fixtures"]
        ):
            profile += "\n(deny file-read* (subpath " + quoted(app / folder) + "))"
    if sys.argv[1:] == ["--wav"]:
        import re

        name = os.environ["VOZ_WAV"]
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,96}\.wav", name):
            raise PermissionError()
        folder = root / "audio"
        profile += (
            "\n(allow file-read* (literal "
            + quoted(folder)
            + ") (literal "
            + quoted(folder / name)
            + "))"
        )
    print(round(verified, 4))
    print(profile)


tmp = Path(os.environ["TMPDIR"]).resolve(strict=True)
if (
    tmp.parent != Path("/private/tmp")
    or not tmp.name.startswith("voz-")
    or tmp.stat().st_uid != os.getuid()
    or tmp.stat().st_mode & 0o077
):
    raise PermissionError()
run(tmp)
