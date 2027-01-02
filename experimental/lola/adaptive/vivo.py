"""Local turn protocol. Mono PCM passes over private standard streams."""
import base64, json, re, struct, subprocess, sys
from pathlib import Path
root = Path(__file__).resolve().parent
sys.path.insert(0,str(root))
from detector import analyzer, VADState
from num2words import num2words

from relay import route, answer, fixed
import contextlib, copy, gc
stt=voice=reply=None
facts={}
pending=[]

last_session=last_question=""
def safe(line):
    line=re.sub(r"```[\s\S]*?(?:```|$)|<oai-mem-citation>[\s\S]*"," ",line)
    line=re.sub(r"(?i)(?:api[_ -]?key|password|contraseña|token|bearer|secret)\s*[:= ]+\S+|[\w.+-]+@[\w.-]+|(?:https?://|/Users/|sk-|ghp_)\S+|[a-zA-Z0-9_-]{32,}","[omitido]",line)
    return " ".join(line.split())
def session_status(info,key):
    flow=info.get("live") or {}
    phase=flow.get("phase","unknown")
    state=info.get("state","CU")
    event=safe(flow.get('event') or info.get('event',''))
    asking=bool(re.search(r"pantalla|página|pagina|terminal|qu[eé] (?:ves|sale|aparece|dice|muestra|pasa)|estado|list[oa]|termin|respond|proces|trabaj|qued[oó] pegad|sigue|acab[oó]|demora|cu[aá]nto falta|ya est|en qu[eé]|c[oó]mo (?:va|est)|^y ahora|novedad|av[ií]sa|esperando|recibi[oó]",key))
    if phase=="needsInput":return event or "Codex espera una decisión tuya."
    if phase=="decisionSent":return "Tu respuesta salió. Falta que Codex confirme el cierre."
    if phase=="sending":return "Pedí el envío. Aún no tengo confirmación de Codex."
    if phase=="queued":return "Tu petición está en cola. Codex todavía no confirmó que empezó a procesarla."
    if phase=="uncertain":return "No tengo acuse de Codex. No voy a repetir el envío."
    if phase=="offline":return "Perdí la conexión con Codex. No puedo verificar qué pasa ahora."
    if phase=="connecting":return "Todavía estoy conectando con Codex."
    if phase=="retrying":return "Codex informó un error y está reintentando. Todavía no hay respuesta final."
    if phase=="error":return "Codex informó un error. Todavía no puedo confirmar el resultado."
    if phase=="sync":return "El turno terminó. Todavía estoy esperando que aparezca su respuesta en el historial."
    if phase=="interrupted" or (phase=="unknown" and state=="CS"):
        return "El turno se interrumpió. No puedo dar la tarea por terminada."
    if phase=="failed" or (phase=="unknown" and state=="CF"):
        return "Codex terminó con un error. No hay un resultado confirmado."
    ongoing={"working":"Codex sigue procesando tu petición.","command":"Codex está ejecutando un comando.","writing":"Codex está escribiendo la respuesta.","planning":"Codex está preparando un plan.","editing":"Codex está trabajando en cambios de archivos.","tool":"Codex está usando una herramienta.","search":"Codex está haciendo una búsqueda.","context":"Codex está compactando el contexto.","finishing":"Estoy esperando el cierre del turno."}
    if phase in ongoing or (phase=="unknown" and state=="CW"):
        lead=ongoing.get(phase,"El último registro muestra un turno en curso.")
        if re.fullmatch(r"\d+ de \d+",flow.get('plan','')):lead+=" El plan lleva "+flow['plan']+" pasos completados."
        if re.search(r"cu[aá]nto (?:falta|demora|queda)|pegad|atascad",key):return lead+" No tengo una estimación fiable del tiempo restante."
        if re.search(r"av[ií]sa|notif[ií]ca",key):
            if flow.get('watch')=="yes":return lead+" Te avisaré al terminar mientras siga conectada."
            return lead+" Necesito la conexión en vivo para avisarte."
        return lead+" Todavía no hay una respuesta final."
    if state=="CU" and asking:return "No tengo un estado verificable para esta sesión."
    if re.search(r"pantalla|página|pagina|terminal|qu[eé] (?:ves|aparece)",key) and state=="CD":
        if info.get('planOnly'):return "Codex terminó de proponer un plan. No tengo confirmación de que se haya implementado. La terminal puede pedirte decidirlo allí."
        if not info.get("hasResult",True):return "El turno terminó sin una respuesta final visible."
    return None
history={}
def flat(s):
    return " ".join(re.findall(r"\w+",s.lower()))

def echo(s,t):
    a,b=flat(s),flat(t)
    if not a or not b:return False
    return a==b or (len(b.split())>=3 and not a.replace(b,'').strip())

def ask_lola(info,text):
    session=info.get("session","")
    key=flat(text)
    if history.get("id")!=session:
        forget_prefix()
        history.clear()
        history['id']=session
    def match(pattern):return re.search(pattern,key)
    if match(r"\b(qui[eé]n eres|qu[eé] (?:eres|puedes hacer|haces t[uú])|cu[aá]l es tu (?:funci[oó]n|rol)|para qu[eé] sirves|eres codex|c[oó]mo te llamas)\b"):
        return "Soy Lola, tu enlace con Codex. Te cuento qué avanzó, qué falta y qué necesita de ti. También puedo pasarle instrucciones cuando las confirmes."
    if not session:return "Dime conecta sesión uno, o el número de la sesión que quieres consultar."
    event=safe(info.get('event','Sin conexión en vivo.'))
    state=info.get('state','CU')
    activity=session_status(info,key)
    if activity:return activity
    if info.get("hasResult")==False and state=="CD":return "El turno terminó sin una respuesta final visible."
    rows=[]
    for role,line in info.get('messages',[]):
        line=safe(line)
        if line:rows.append((role,line))
    last_user=max((i for i,r in enumerate(rows) if r[0]=='Usuario'),default=-1)
    requests=[s for r,s in rows if r=='Usuario']
    def useful(pair):
        return pair[0]!='Usuario' and not any(echo(pair[1],u) for u in requests)
    latest=[pair for pair in rows[last_user+1:] if useful(pair)]
    last_words=next((v for r,v in reversed(latest) if r=='Codex' and not v.startswith('Registro de comando')),None)
    decision=match(r"qu[eé] (?:necesita|espera|quiere|requiere|me pide|me pregunta)|tengo que (?:responder|decidir|hacer)|depende de m[ií]|pendiente de m[ií]|tiene (?:alguna )?(?:duda|pregunta)")
    if match(r"aproba|aprobar|permiso|autorizaci[oó]n") and not match(r"por qu[eé]|para qu[eé]"):return event
    if decision:
        if event.startswith(('Codex pregunta','Codex pide','Aprobación pendiente','Respuesta pendiente')):return event
        if last_words and '?' in last_words:
            q=last_words[last_words.rfind('¿'):] if '¿' in last_words else last_words
            return "Codex te pregunta: "+q[:320]
        if not last_words:return event
    if match(r"\b(lee|léeme|repite)\b.*\b(últim[oa]|respuesta|mensaje)\b"):
        return last_words[:500] if last_words else "Codex aún no dejó una respuesta nueva."
    if not rows:return "No veo mensajes de esta sesión. No puedo confirmar avances."
    if match(r"qu[eé] (?:te |le |les )?(?:pedí|pedi|solicité)|mi (?:última )?(?:petición|instrucción)"):
        if requests:return "Tu último pedido en Codex fue: "+requests[-1][:260]
        return "No encuentro tu petición en el tramo visible."
    delta=match(r"qu[eé] (?:cambi[oó]|hay de nuevo|novedades|avanz[oó])|desde (?:la [uú]ltima|antes)|^y ahora$|alguna novedad")
    prev=history.get("rows")
    changed=latest
    if delta and prev:
        if prev==rows and state==history.get("state"):return "Sin novedades desde mi último informe."
        overlap=next((n for n in range(min(len(prev),len(rows)),0,-1) if prev[-n:]==rows[:n]),0)
        if overlap:changed=[x for x in rows[overlap:] if useful(x)]
    broad=match(r"c[oó]mo (?:va|anda|est[aá])|qu[eé] (?:pasa|est[aá] (?:haciendo|pasando)|hizo|avances)|resum|en qu[eé] (?:va|est|qued)|ponme al d[ií]a|avance|actual[ií]zame")
    if delta or broad or decision or not prev:
        history.update(rows=rows,state=state)
    if not latest or (delta and not changed):
        if state=="CW":return "Codex sigue trabajando. Aún no informó un resultado para tu último pedido."
        if state=="CS":return "El turno fue interrumpido. No hay un resultado nuevo confirmado."
        if state=="CF":return "El turno terminó con error. No tengo detalles confirmados de la causa."
        if any(not useful(x) for x in rows[last_user+1:]):return "Codex repitió tu pedido sin dar un resultado. Te sugiero pedirle un avance concreto."
        return "Todavía no veo una respuesta nueva de Codex."
    advice=match(r"recomiendas|sugieres|har[ií]as|conviene|qu[eé] hago|siguiente paso")
    goal="Responde la duda concreta en una frase. Si no hay evidencia di exactamente No consta en la conversación."
    if broad or delta:goal="Resume el avance concreto y lo pendiente. Di qué se detectó y si se solucionó solo cuando haya pruebas. No agregues recomendaciones ni relaciones causales. Dos frases cortas como máximo."
    if decision:goal="Identifica solo la decisión o dato que Codex pide al usuario. Si no pide nada responde No veo una decisión pendiente."
    if advice:goal="Da una recomendación específica basada en un pendiente real. Empieza con Te sugiero. No la presentes como una acción ya hecha."
    facts=changed if delta else latest
    if (broad or delta) and last_words:
        ratio=re.fullmatch(r"(?:[\w -]{1,36}[: ]+)?(\d{1,6})\s*/\s*(\d{1,6})[.]?",last_words)
        if ratio and 0<=int(ratio[1])<=int(ratio[2]) and int(ratio[2])>0:
            noun=" casos" if requests and "casos" in flat(requests[-1]) else ""
            return f"Codex informó un avance de {ratio[1]} de {ratio[2]}{noun}."
    if delta and len(facts)==1 and len(facts[0][1])<180 and not re.search(r"(?i)\b(voy|haré|revisé|he|hice|puedo|necesito|encontré|corregí)\b",facts[0][1]):
        return "La novedad es esta: "+facts[0][1]
    if advice and last_words:
        step=re.search(r"(?i)\bfalta (?!nada)([a-záéíóú]+(?:ar|er|ir) [^.!?]{2,120})[.!?]",last_words)
        if step:return "Te sugiero "+step[1]+". Es la comprobación que Codex dejó pendiente."
    if match(r"publicaron|publicado|publicó") and last_words and re.search(r"(?i)\bno (he publicado|se (ha )?publicó|se ha publicado|está publicad[oa])",last_words):
        return "No. Codex indicó que aún no se publicó."
    if delta or broad or decision:previous=""
    else:previous=history.get('exchange','')
    result=safe(generate(facts,safe(text),previous,goal,session=session))
    if broad and last_words and re.search(r"(?i)\b(tras|después de|gracias a)\b",result) and not re.search(r"(?i)\b(tras|después de|gracias a)\b",last_words) and len(last_words)<=220:
        parts=re.split(r"(?<=[.!?]) +",last_words)
        pending=[v for v in parts if re.match(r"(?i)^(falta |queda pendiente |se necesita )",v)]
        proof=[v for v in parts if re.match(r"(?i)^(pasaron |fallaron |se verificó |se comprobó )",v)]
        if pending and proof:
            result=proof[-1]+" "+pending[-1]
        else:result="Codex informó: "+last_words
    if not advice:
        result=re.split(r"(?i)(?<=\.) (?:ahora debes|debes|te recomiendo|te sugiero|puedes |deberías)",result)[0]
    if not result or any(echo(result,u) for u in [text]+requests) or re.search(r"(?i)\b(?:soy codex|he enviado|ya envié|ya aprobé|acabo de enviar|he aprobado)\b",result):
        result="No encuentro un avance verificable en la última respuesta de Codex."
    if result and not advice and not decision and (broad or delta) and state in ("CS","CF"):
        result=("El turno se interrumpió. " if state=="CS" else "El turno terminó con error. ")+result
    history['exchange']=json.dumps([safe(text)[:150],result[:300]],ensure_ascii=False)
    return result

def finish_report(payload):
    try:note=json.loads(payload)
    except ValueError:return "No pude verificar el resultado."
    message=safe(note.get('text',''))
    order=safe(note.get('order',''))
    if not message or echo(message,order):return "Codex terminó el turno, pero no aportó un resultado nuevo."
    if '[omitido]' in message:return "Codex respondió con datos que conviene revisar en pantalla."
    if len(message)<=135:return "Codex respondió: "+message
    out=safe(generate([["Codex",message]],"¿Qué resultado obtuvo Codex?","","Resume solo el resultado con sus limitaciones. Una frase breve, sin consejos ni instrucciones."))
    if not out or echo(out,order) or re.search(r"(?i)soy codex|ya envié|ya aprobé",out):return "Codex terminó. Revisa su respuesta en la sesión."
    return out if "codex" in out.lower() else "Según Codex, "+out

def launch_voice():
    return subprocess.Popen([root/'voz',root/'voz.yaml',root/'voice/lola.safetensors','--flow'],
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE)

def synthesis():
    global voice
    if voice is None:
        voice=launch_voice()
        if voice.stdout.read(2)!=b'C1':raise RuntimeError()
    return voice

def send(**fields):
    print(json.dumps(fields),flush=True)

def turn(data, mode, index, previous):
    global stt, facts
    if mode==3:
        text=""
        phrase=data.decode("utf8")
    else:
        vad = analyzer()
        if not any(vad.analyze_audio(data[j:j+1024]) is VADState.SPEAKING
                   for j in range(0,len(data)-1023,1024)):
            send(error="No detecté voz. Acércate al micrófono y vuelve a intentar.")
            return previous
        text=recognize(data)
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

    def speak(phrase):
        nonlocal discard_turn
        clean = " ".join(phrase.split())
        clean = "".join(c for c in clean if c.isprintable())
        words = re.sub(r'\b[0-9]{1,9}\b',lambda m:num2words(int(m[0])),clean)
        while words:
            cut = len(words) if len(words)<=180 else max(words.rfind(" ",0,180),0) or 180
            part = words[:cut].strip()
            words = words[cut:].strip()
            if not part: continue
            if not synth(synthesis(),part,emit_chunk,streaming):return False
        return True
    global last_session,last_question
    if mode==3:
        if phrase.startswith(chr(30)):phrase=finish_report(phrase[1:])
        accepted=speak(phrase)
    elif mode==0 and re.match(r"^(?:lola[ ,]+)?(?:conecta|conectar|desconecta|desconectar|sesiones|lista de sesiones|activar manos libres|desactivar manos libres|repite la solicitud|inicia la petici[oó]n|dile|p[ií]dele|env[ií]ale|manda a|s[ií](?:,? lola)?[.!? ]*$|no(?:,? lola)?[.!? ]*$)\b",text.lower().strip(" ¿¡?!.")):
        send(question=text,answer="",done=True)
        return previous
    else:
        send(query="transcript")
        n,=struct.unpack("<I",sys.stdin.buffer.read(4))
        if not 0<n<=131072:raise ValueError()
        info=json.loads(sys.stdin.buffer.read(n))
        result=ask_lola(info,text)
        if mode==1:
            send(question=text,answer=result,done=True)
            return previous
        accepted=speak(result)
    if streaming and accepted:
        # Let the user discard the last chunk until playback really finishes.
        send(drained=True)
        response=sys.stdin.buffer.read(1)
        if response not in (b"0",b"1",b"D"):raise ValueError()
        discard_turn=response==b"D"
    send(done=True)
    return previous

def synth(voice,part,emit,streaming):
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
        if streaming and len(audio)>=7680:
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

# Each child has fixed arguments and inherits the worker's deny-network sandbox.
# Only this coordinator retains the bounded dialogue across sleep transitions.
language = None
restore_lm = restore_voice = restore_stt = False

def child(file):
    if file not in ('lm.py','stt.py'):
        raise ValueError()
    env=root.parent/'env'
    return subprocess.Popen([env/'bin/python','-I','-B','-u','-S',env/'boot.py',root/file],
        stdin=subprocess.PIPE,stdout=subprocess.PIPE)

def stop(proc):
    if proc is not None:
        proc.stdin.close()
        proc.wait(timeout=8)
        proc.stdout.close()

def request(proc,payload,limit):
    line=json.dumps(payload,ensure_ascii=False).encode()+b'\n'
    if len(line)>limit: raise ValueError("Invalid input length")
    proc.stdin.write(line)
    proc.stdin.flush()
    line=proc.stdout.readline(16385)
    if len(line)>16384 or not line.endswith(b'\n'): raise ValueError("Invalid response")
    return json.loads(line)

def forget_prefix():
    if language is not None:
        language.stdin.write(b'null\n')
        language.stdin.flush()

def generate(facts,question,previous,goal,session=""):
    global language
    if language is None:
        language=child('lm.py')
    answer=request(language,[facts,question,previous,goal,session],131072)
    if not isinstance(answer,str): raise ValueError()
    return answer

def start_asr():
    global stt
    if stt is None:
        stt=child('stt.py')
        if json.loads(stt.stdout.readline(64))!={'ready':True}:raise RuntimeError()

def recognize(data):
    start_asr()
    return request(stt,{'audio':base64.b64encode(data).decode('ascii')},1240000)['text'].strip()

def park(deep):
    global language,voice,stt,restore_lm,restore_voice,restore_stt
    if language is not None:
        restore_lm=True
        if deep:
            stop(language)
            language=None
        else:
            language.stdin.write(b'park\n')
            language.stdin.flush()
    if voice is not None:
        restore_voice=True
        stop(voice)
        voice=None
    if deep:
        if stt is not None:
            restore_stt=True
            stop(stt)
            stt=None

def warm():
    global language,voice,restore_lm,restore_voice,restore_stt
    if restore_lm:
        if language is None:language=child('lm.py')
        else:
            language.stdin.write(b'warm\n')
            language.stdin.flush()
    start_voice=restore_voice and voice is None
    if start_voice:voice=launch_voice()
    if restore_stt:start_asr()
    if start_voice and voice.stdout.read(2)!=b'C1':raise RuntimeError()
    restore_lm=restore_voice=restore_stt=False

def release():
    global reply,last_session,last_question,restore_lm,restore_voice,restore_stt
    park(True)
    restore_lm=restore_voice=restore_stt=False
    last_session=last_question=""
    reply=None
    pending.clear()
    history.clear()
    facts.clear()

try:
    send(ready=True)
    previous=(-1,None)
    last=None
    i=0
    while i<180:
        header=sys.stdin.buffer.read(4)
        if not header:break
        raw,=struct.unpack('<I',header)
        if raw in (0xfffffffe,0xfffffffd):
            park(raw==0xfffffffd)
            continue
        if raw==0xfffffffc:
            warm()
            continue
        if raw==0xffffffff:
            forget_prefix()
            continue
        if raw==0:
            release()
            previous=(-1,None)
            last=None
            continue
        mode,size=raw>>30,raw&0x1fffffff
        streaming=bool(raw & 0x20000000)
        if streaming and mode not in (0,3):raise ValueError()
        if mode==3:
            if not 1<=size<=4096:raise ValueError()
            streaming=True
        elif not 2048<=size<=928000 or size%2:raise ValueError()
        data=sys.stdin.buffer.read(size)
        if len(data)!=size:raise EOFError()
        previous=turn(data,mode,i,previous)
        i+=1
finally:
    park(True)
