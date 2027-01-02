"""Local turn protocol. Mono PCM passes over private standard streams."""
import base64, json, re, struct, subprocess, sys
from pathlib import Path
root = Path(__file__).resolve().parent
sys.path.insert(0,str(root))
from operaciones import calcular, num2words
from operaciones import recordar
import contextlib, copy, gc
voice=reply=None
facts={}
pending=[]

def synthesis():
    global voice
    if voice is None:
        voice=stack.enter_context(subprocess.Popen([root/'voz',root/'voz.yaml',root/'voice/lola.safetensors','--flow'],
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE))
        if voice.stdout.read(2)!=b'C1':raise RuntimeError()
    return voice

def respond(q,speak):
    global facts,reply
    if reply is None:
        candidate=copy.deepcopy(facts)
        direct=q["computed"] or recordar(q["text"].replace("<|","").replace("|>",""),candidate)
        if direct:
            facts=candidate
            pending.append((q,direct))
            return dict(text=direct,end='text')
        from lm import reply,seed
        if not seed(pending,facts,q):
            for earlier,_ in pending: reply(earlier)
        pending.clear()
    return reply(q,speak)


def send(**fields):
    print(json.dumps(fields),flush=True)

def turn(data, mode, index, previous):
    global facts
    text=data.decode("utf-8").strip()
    if not text:
        send(error="No reconocí voz. Vuelve a intentarlo.")
        return previous
    if not 0 < len(text) <= 512:
        send(error="Repite una frase más corta.")
        return previous
    text=" ".join(text.split())
    if mode==2:
        send(question=text,answer="",done=True)
        return previous
    key, end = previous
    discard_turn=False
    def emit_chunk(part,pcm):
        nonlocal discard_turn
        send(question=text,answer=part,pcm=base64.b64encode(pcm).decode(),segment=True)
        response=sys.stdin.buffer.read(1)
        if response not in (b"0",b"1",b"D"):
            raise ValueError("Invalid playback acknowledgement")
        discard_turn=response==b"D"
        return response==b"1"

    initial=True
    def speak(phrase):
        nonlocal discard_turn,initial
        clean = " ".join(phrase.split())
        clean = "".join(c for c in clean if c.isprintable())
        words = re.sub(r'\b[0-9]{1,9}\b',lambda m:num2words(int(m[0])),clean)
        while words:
            cut = len(words) if len(words)<=180 else max(words.rfind(" ",0,180),0) or 180
            part = words[:cut].strip()
            words = words[cut:].strip()
            if not part: continue
            if not synth(synthesis(),part,emit_chunk,streaming,initial):return False
            initial=False
        return True
    before=facts
    marker=len(pending)
    ans = respond(dict(text=text,computed=calcular(text),key=index,accept=key,previous=end),speak if mode==0 else None)
    if mode==1:
        send(question=text,answer=" ".join(ans["text"].split()),done=True)
        return index,ans["end"]
    accepted=not ans.get("cancelled")
    if accepted:
        accepted=speak(ans.get("remaining",ans["text"]) if ans["text"] else "¿Puedes repetirlo?")
    if streaming and accepted:
        # Let the user discard the last chunk until playback really finishes.
        send(drained=True)
        response=sys.stdin.buffer.read(1)
        if response not in (b"0",b"1",b"D"):raise ValueError()
        discard_turn=response==b"D"
    if discard_turn and reply is None:
        facts=before
        del pending[marker:]
    if accepted and len(ans["text"])>320:
        send(done=True,question=text,answer=ans["text"])
    else:
        send(done=True)
    return previous if discard_turn else (index,ans["end"])

def synth(voice,part,emit,streaming,initial):
    spoken=part.encode()
    if not 0<len(spoken)<=2048:raise ValueError()
    voice.stdin.write(struct.pack('<I',len(spoken))+spoken)
    voice.stdin.flush()
    audio=bytearray()
    total=0
    while True:
        n,=struct.unpack('<I',voice.stdout.read(4))
        if n==0: break
        if n==0xffffffff:raise TimeoutError("Expired synthesis")
        if n%2 or n>3840 or total+n>2880000:raise ValueError()
        chunk=voice.stdout.read(n)
        if len(chunk)!=n:raise EOFError()
        audio.extend(chunk)
        total+=n
        # Deliver only the initial 80 ms early, then restore 160 ms batches.
        if streaming and len(audio)>=(3840 if initial else 7680):
            initial=False
            if not emit(part,audio):
                voice.stdin.write(bytes(4))
                voice.stdin.flush()
                if voice.stdout.read(4)!=b"\xff"*4:raise ValueError("Invalid cancellation")
                return False
            audio.clear()
        voice.stdin.write(b"\xff"*4)
        voice.stdin.flush()
    if not total:raise ValueError()
    return not audio or emit(part,audio)

def release():
    global voice,reply
    if voice is not None:
        voice.stdin.close()
        voice.wait(timeout=5)
        voice=None
    reply=None
    pending.clear()
    facts.clear()
    model=sys.modules.pop("lm",None)
    if model is not None:
        model.release()
    gc.collect()

with contextlib.ExitStack() as stack:
    send(ready=True)
    previous=(-1,None)
    last=None
    i=0
    while i<24:
        header=sys.stdin.buffer.read(4)
        if not header:break
        raw,=struct.unpack('<I',header)
        if raw==0:
            release()
            previous=(-1,None)
            last=None
            continue
        mode,size=raw>>30,raw&0x0fffffff
        streaming=bool(raw & 0x20000000)
        if streaming and mode!=0:raise ValueError()
        if mode>2 or not (raw & 0x10000000) or size>2048:raise ValueError()
        data=sys.stdin.buffer.read(size)
        if len(data)!=size:raise EOFError()
        if last is not None and last!=mode:
            release()
            previous=(-1,None)
        last=mode
        previous=turn(data,mode,i,previous)
        i+=1
    if voice is not None:voice.stdin.close()
