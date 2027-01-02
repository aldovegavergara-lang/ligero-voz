"""Deterministic voice front-end. No messaging API or transcript access."""
import re
def route(text):
    s=' '.join(re.findall(r'\w+',text.lower()))
    if re.search(r'\b(?:no mandes|no env[ií]es|olvida la orden|descarta|cancela el env[ií]o)\b',s):return 'cancel'
    if re.search(r'\b(?:dile|p[ií]dele|ind[ií]cale|av[ií]sale|m[aá]ndale|env[ií]ale|transmite)\b',s):return 'draft'
    if re.search(r'\b(?:aprueba|autoriza|env[ií]a|publica|confirma|borra|permite)\b',s):return 'deny'
    if re.search(r'\bcu[aá]ntas sesiones\b',s):return 'count'
    if re.search(r'\b(?:aprobaci[oó]n|permiso|permisos|aprobar)\b',s):return 'permission'
    if re.search(r'\b(?:sesi[oó]n|sesiones|agente|coordinador|termin[oó]|bloquead[oa]|avance|pendientes|trabajando|c[oó]mo va|estado)\b',s):return 'state'
    return 'unknown'
fixed={'draft':'Borrador sin enviar. Revisa la instrucción en pantalla.',
       'cancel':'No se envió nada.', 'deny':'No tengo permiso para enviar ni aprobar acciones.',
       'unknown':'Puedo consultar el estado de Claude Code o preparar una instrucción.'}
states={'N':'No veo sesiones activas en el listado de Claude Code.',
        'E':'No pude comprobar el estado de Claude Code.',
        'M':'Veo varias sesiones. Necesito identificar al coordinador.',
        'W':'La sesión está trabajando. No tengo detalles de la tarea.',
        'P':'La sesión espera una decisión de permisos.',
        'B':'La sesión necesita tu intervención.',
        'I':'La sesión está inactiva. No puedo confirmar si terminó la tarea.',
        'D':'El último turno terminó. Eso no confirma el resultado de las pruebas.',
        'F':'La sesión terminó con un error.',
        'S':'La sesión está detenida.'}
def answer(intent,code):
    if code.startswith("C"):return states.get(code,states["CU"])
    if intent in fixed:return fixed[intent]
    if intent=='count' and code.isdigit():return 'Sesiones visibles en Claude Code: '+str(int(code))+'.'
    if intent=='permission' and code not in ('N','E','M','P'):return 'No veo una solicitud de permiso confirmada en esa sesión.'
    return states.get(code,states['E'])
states.update({f"T{i}":f"El coordinador informa que lleva {i} de cuatro casos de prueba." for i in range(5)})
fixed['unknown']='Puedes preguntar cómo va la sesión o elegir solo transcripción para dictar.'
states.update({'CX':'Primero selecciona una sesión de Codex.',
 'CU':'No pude verificar el último turno de Codex.',
 'CW':'El último turno figura en curso. No puedo confirmar el avance.',
 'CD':'El último turno terminó. Eso no confirma el resultado de la tarea.',
 'CS':'El último turno fue interrumpido.',
 'CF':'El último turno terminó con un error.',
 'CP':'No puedo comprobar permisos. Revisa la ventana de Codex.'})
