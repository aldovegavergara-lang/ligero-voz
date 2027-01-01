from pathlib import Path
import json, copy, sys
from time import perf_counter as now
from mlx_lm.models.qwen3_5 import Model, ModelArgs
from tokenizers import Tokenizer

sys.path.insert(0, str(Path(__file__).parent))
from operaciones import recordar
import mlx.core as mx
import mlx.nn as nn

mx.set_cache_limit(32 * 1024**2)
folder = Path(__file__).parent / "qwen"
t = Tokenizer.from_file(str(folder / "tokenizer.json"))
cfg = json.loads((folder / "config.json").read_text())
m = Model(ModelArgs.from_dict(cfg))
weights = m.sanitize(mx.load(str(folder / "model.safetensors")))
nn.quantize(
    m,
    **cfg["quantization"],
    class_predicate=lambda p, l, names=weights.keys(): hasattr(l, "to_quantized")
    and p + ".scales" in names,
)
m.load_weights(list(weights.items()), strict=True)
m.eval()
del weights
mx.eval(m.parameters())
system = "Conversas por voz en español de Chile. Responde en tres a siete palabras, salvo si te piden un resumen. Habla con calidez, sin exclamaciones. Si te dan un dato confirma únicamente lo nuevo. Evita recitar el plan. Si preguntan, contesta solo lo pedido. Aplica las correcciones. Si falta un dato di «No me lo dijiste». Solo para un resumen incluye lugar, día y todos los acuerdos actuales en una frase. Escribe números con palabras."


def emit(**kw):
    print(json.dumps(kw, ensure_ascii=False), flush=True)


def encode(text):
    return mx.array([t.encode(text, add_special_tokens=False).ids])


cache = m.make_cache()
mx.eval(m(encode("<|im_start|>system\n" + system + "<|im_end|>\n"), cache=cache))
eos_id = t.token_to_id("<|im_end|>")
committed = (cache, {})
pending = None
candidate = None


def reply(q):
    global committed, pending, candidate
    start = now()
    if pending is not None and q["accept"] == pending:
        committed = candidate
    pending = q["key"]
    candidate = copy.deepcopy(committed)
    current, facts = candidate
    text = q["text"].replace("<|", "").replace("|>", "")
    suffix = (
        "<|im_start|>user\n"
        + text.strip()
        + "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    )
    if q.get("previous"):
        suffix = ("\n" if q["previous"] == "eos" else "<|im_end|>\n") + suffix
    answer = q.get("computed") or recordar(text, facts)
    if answer:
        mx.eval(m(encode(suffix + answer), cache=current))
        return dict(text=answer, end="text", sec=now() - start)
    x = encode(suffix)
    ids = []
    out = ""
    end = "text"

    def step(x):
        return mx.argmax(m(x, cache=current)[:, -1, :], axis=-1, keepdims=True)

    x = step(x)
    for _ in range(52):
        y = step(x)
        mx.async_eval(y)
        tok = x.item()
        if tok == eos_id:
            end = "eos"
            break
        ids.append(tok)
        out = t.decode(ids).strip()
        if out.endswith((".", "!", "?")):
            break
        x = y
    return dict(text=out, end=end, sec=now() - start)


if __name__ == "__main__":
    emit(ready=True)
    for line in sys.stdin:
        emit(**reply(json.loads(line)))
