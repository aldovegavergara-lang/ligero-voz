from pathlib import Path
import json, copy, sys
from time import perf_counter as now
from mlx_lm.models.qwen3_5 import Model, ModelArgs
from tokenizers import Tokenizer

sys.path.insert(0, str(Path(__file__).parent))
from operaciones import recordar
import mlx.core as mx
import mlx.nn as nn

mx.set_cache_limit(16 * 1024**2)
folder = Path(__file__).parent / "qwen"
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
mx.async_eval(m.parameters())
t = Tokenizer.from_file(str(folder / "tokenizer.json"))
system = "Conversas por voz en español de Chile. Usa las palabras y frases necesarias para explicar bien la idea. Empieza con una frase breve que responda directamente. Adapta el detalle a la pregunta, sin relleno ni repeticiones. Una pregunta simple admite una respuesta breve. No tienes un límite de palabras. Habla con calidez, sin exclamaciones. Si te dan un dato confirma únicamente lo nuevo. Evita recitar el plan. Si preguntan, contesta solo lo pedido. Aplica las correcciones. Si falta un dato di «No me lo dijiste». Cuando resumas el plan, incluye los datos acordados. Escribe números con palabras."


def emit(**kw):
    print(json.dumps(kw, ensure_ascii=False), flush=True)


def encode(text):
    return mx.array([t.encode(text, add_special_tokens=False).ids])


def system_cache():
    # Only constant instructions are precomputed. No user data is serialized.
    data, meta = mx.load(str(folder / "system.safetensors"), return_metadata=True)
    state = m.make_cache()
    if meta.get("system") != system or len(data) != 2 * len(state):
        raise ValueError("Incompatible system state")
    for i, layer in enumerate(state):
        a, b = data[f"{i}.a"], data[f"{i}.b"]
        if hasattr(layer, "cache"):
            if (a.shape != (1, 3, 8192) or b.shape != (1, 32, 128, 128)
                    or a.dtype != mx.bfloat16 or b.dtype != mx.float32):
                raise ValueError("Invalid recurrent state")
            layer.cache = [a, b]
        else:
            if (a.shape != (1, 4, 143, 256) or b.shape != a.shape
                    or a.dtype != mx.bfloat16 or b.dtype != a.dtype):
                raise ValueError("Invalid attention state")
            layer.keys, layer.values = a, b
            layer.offset = a.shape[2]
    mx.eval(data, m.parameters())
    return state


cache = system_cache()
eos_id = t.token_to_id("<|im_end|>")
committed = (cache, {})
pending = None
candidate = None


def release():
    global m,cache,t,committed,pending,candidate
    mx.synchronize()
    m=cache=t=committed=None
    pending=candidate=None
    mx.clear_cache()


from loopguard import Guard
from extension import count,length

def prompt_tokens(prompt, previous, answer=""):
    boundary = "" if not previous else ("\n" if previous == "eos" else "<|im_end|>\n")
    return encode(boundary + "<|im_start|>user\n" + prompt
                  + "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n" + answer)


def seed(history, facts, q):
    """Batch only acknowledged direct answers. Keep the system cache separate."""
    global committed
    if len(history) < 2 or q["accept"] != history[-1][0]["key"]:
        return False
    previous, size, parts = -1, 0, []
    for item, answer in history:
        if item["accept"] != previous or item["previous"] != (None if previous == -1 else "text"):
            return False
        text = item["text"].replace("<|", "").replace("|>", "").strip()
        if Guard(text).story:
            return False
        part = prompt_tokens(text, item["previous"], answer)
        size += part.shape[1]
        if size > 128:
            return False
        parts.append(part)
        previous = item["key"]
    restored = copy.deepcopy(cache)
    mx.eval(m.model(mx.concatenate(parts, axis=1), cache=restored))
    committed = (restored, copy.deepcopy(facts))
    return True


def reply(q, speak=None, _retry=False):
    global committed, pending, candidate
    start = now()
    if pending is not None and q["accept"] == pending:
        committed = candidate
    pending = q["key"]
    candidate = copy.deepcopy(committed)
    current, facts = candidate
    text = q["text"].replace("<|", "").replace("|>", "")
    guard=Guard(text)
    target=length(text) if not guard.literal else 0
    if target>2501:
        candidate=committed
        note="Para esa extensión necesito dividir la respuesta en entregas. ¿Empezamos con la primera?"
        return dict(text=note,remaining=note,end=q.get("previous"),sec=now()-start)
    prompt=text.strip()
    if guard.story:
        prompt += " Narra directamente una historia original con inicio y desenlace. Cambia los personajes y el escenario respecto de las anteriores. No cites la petición."
    if _retry:
        if guard.story:
            prompt += " Abre con una línea de diálogo directo entre dos personajes, sin introducción."
        else:
            prompt += " Resuelve la petición de forma directa con tus propias palabras, sin repetir la pregunta."
    answer = q.get("computed") or recordar(text, facts)
    x = prompt_tokens(prompt, q.get("previous"), answer or "")
    if answer:
        mx.eval(m.model(x, cache=current))
        return dict(text=answer, end="text", sec=now() - start)
    ids = []
    out = ""
    end = "text"

    def step(x):
        # Only the last prompt position predicts the next token.
        model=m.language_model
        last=model.model(x,cache=current)[:, -1:, :]
        logits=(model.model.embed_tokens.as_linear(last) if model.args.tie_word_embeddings
                else model.lm_head(last))
        return mx.argmax(logits[:,0,:],axis=-1,keepdims=True)

    def recover():
        nonlocal sent
        global candidate
        candidate=committed
        if not sent and not _retry:
            return reply(q,speak,True)
        note="Me trabé. ¿Puedes pedírmelo de otra forma?"
        return dict(text=note,remaining=note,end=q.get("previous"),sec=now()-start)

    x = step(x)
    sent = 0
    checked = 0
    prefix=""
    closing=False
    continuations=0
    limit=min(8192,max(4096,3*target+640))
    def continue_scene(end,close):
        instruction=("Escribe solo el desenlace de la historia en un párrafo breve, con una última escena concreta. No resumas ni repitas el texto anterior." if close else
                     "Continúa esta misma historia directamente con una nueva escena que haga avanzar la acción. Mantén los personajes y el hilo. No la cierres aún ni repitas la introducción.")
        if not guard.story:
            instruction=("Cierra la explicación con una conclusión breve. No repitas los párrafos anteriores." if close else
                         "Continúa directamente con el punto siguiente de la misma respuesta. Desarrolla detalles y ejemplos pertinentes sin repetir lo expuesto.")
        sep="\n" if end=="eos" else "<|im_end|>\n"
        return step(encode(sep+"<|im_start|>user\n"+instruction+"<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"))

    for pos in range(limit):
        y = step(x)
        mx.async_eval(y)
        tok = x.item()
        if tok == eos_id:
            if target and count(out)<target and continuations<10 and pos+96<limit:
                continuations+=1
                prefix=out+" "
                ids.clear()
                x=continue_scene("eos",False)
                continue
            end = "eos"
            break
        ids.append(tok)
        out = prefix+t.decode(ids).strip()
        if len(ids)>=9 and (out.endswith((".", "!", "?", ",", ";", ":")) or len(ids)%5==0) and guard.loop(out):
            return recover()
        if len(out)>checked and (not guard.story or checked or len(out.split())>=10) and (out.endswith((".", "!", "?")) or (len(out)-checked>=36 and out.endswith((",", ":", ";")))) :
            piece = out[checked:].strip()
            if guard.duplicate(out,facts) or guard.reject(piece):return recover()
            checked=len(out)
            if speak and piece and not speak(piece):
                return dict(text=out,end="text",cancelled=True)
            if speak:sent=len(out)
            if not target and pos+96>=limit and out.endswith((".","!","?")):
                break
            if target and out.endswith((".","!","?")):
                if not closing and count(out)>=target and pos+96<limit:
                    closing=True
                    prefix=out+" "
                    ids.clear()
                    x=continue_scene("text",True)
                    continue
                if closing and count(out[len(prefix):])>=95:break
                if pos+96>=limit:break
        x = y
    if guard.duplicate(out,facts) or guard.loop(out) or guard.reject(out[checked:].strip()):return recover()
    if not target and end!="eos" and pos+96>=limit:
        out=out.rstrip()+" Alcancé el límite de esta entrega. ¿Quieres que siga?"
    if target and count(out)<target:
        out=out.rstrip()+" Quedé por debajo de la extensión pedida. ¿Quieres que continúe?"
    return dict(text=out, remaining=out[sent:], end=end, sec=now() - start)


if __name__ == "__main__":
    emit(ready=True)
    for line in sys.stdin:
        emit(**reply(json.loads(line)))
