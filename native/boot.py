import sys

folder = __file__.rsplit("/", 1)[0] + "/lib/python3.12"
sys.path[:] = [folder + "/runtime", folder + "/runtime/lib-dynload", folder + "/site-packages"]
import importlib.util

for module in (
    "socket",
    "_socket",
    "_hashlib",
    "ssl",
    "http",
    "urllib.request",
    "requests",
    "huggingface_hub",
    "asyncio",
    "httpx",
    "pip",
):
    if importlib.util.find_spec(module) is not None:
        raise RuntimeError("Unexpected module " + module)
sys.argv.pop(0)
__file__ = sys.argv[0]
exec(compile(open(__file__, "rb").read(), __file__, "exec"), globals())
