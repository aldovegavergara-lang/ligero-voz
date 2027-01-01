import ctypes as c, json
from pathlib import Path
from types import SimpleNamespace

_lib = c.CDLL(str(Path(__file__).with_name("liblex.dylib")))
ptr = c.c_void_p
for f, args, out in (
    (_lib.lex_load, [c.c_char_p, c.c_size_t], ptr),
    (_lib.lex_run, [ptr, c.c_char_p, c.c_size_t], ptr),
    (_lib.lex_free, [ptr], None),
    (_lib.lex_drop, [ptr], None),
):
    f.argtypes = args
    f.restype = out


class Tokenizer:
    @classmethod
    def from_file(cls, path):
        app = Path(__file__).parents[5] / "app"
        p = Path(path)
        if (
            p not in (app / "base/tokenizer.json", app / "qwen/tokenizer.json")
            or p.resolve() != p
        ):
            raise PermissionError()
        data = p.read_bytes()
        obj = cls()
        obj.handle = _lib.lex_load(data, len(data))
        if not obj.handle:
            raise ValueError()
        return obj

    def __del__(self, drop=_lib.lex_drop):
        if getattr(self, "handle", None):
            drop(self.handle)

    def _query(self, **kw):
        data = json.dumps(kw, ensure_ascii=False).encode()
        p = _lib.lex_run(self.handle, data, len(data))
        if not p:
            raise ValueError()
        try:
            return json.loads(c.string_at(p))
        finally:
            _lib.lex_free(p)

    def encode(self, text, add_special_tokens=False):
        if add_special_tokens:
            raise ValueError()
        return SimpleNamespace(ids=self._query(encode=text))

    def decode(self, ids):
        return self._query(decode=list(ids))

    def token_to_id(self, token):
        return self._query(id=token)
