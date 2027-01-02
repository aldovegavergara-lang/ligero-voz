"""Spanish word targets are distinct from the engine's safety budget."""
import re


def count(text):
    return len(re.findall(r"\b\w+\b", text))

def length(text):
    q=" ".join(text.casefold().translate(str.maketrans("áéíóúü","aeiouu")).split())
    if "palabra" not in q or re.search(r"\b(?:no mas de|menos de|maximo|hasta|como mucho|sin superar|a lo sumo|no superes|sin pasar de)\b",q):
        return 0
    if not re.search(r"\b(?:cuenta(?:me|nos)?|contar(?:me|nos)?|inventa\w*|narra\w*|escrib\w*|redact\w*|elabora\w*|explica\w*|dame|prepara\w*|genera\w*|quiero|haz(?:me)?|crea\w*|desarrolla\w*|necesito|resume\w*)\b",q):
        return 0
    q=re.sub(r"(?<=\d)[., ](?=\d{3}\b)","",q)
    units={"un":1,"una":1,"uno":1,"dos":2,"tres":3,"cuatro":4,"cinco":5,"seis":6,"siete":7,"ocho":8,"nueve":9,"diez":10}
    hundreds={"cien":100,"doscient":200,"trescient":300,"cuatrocient":400,"quinient":500,"seiscient":600,"setecient":700,"ochocient":800,"novecient":900}
    m=re.search(r"\b(?:(\d{3,9})|(?:(?:(un|una|uno|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|[0-9]+) )?mil(?: (?:y )?(un[ao]?|\w+ient[oa]s|cien))?)|((?:\w+ient[oa]s|cien))) palabras?\b",q)
    if not m:return 0
    def value(word):
        if not word:return 0
        return units.get(word,hundreds.get(re.sub(r"[oa]s$","",word),0))
    a,b,c,d=m.groups()
    if a:n=int(a)
    elif d:n=value(d)
    else:
        if b and b.isdecimal():k=int(b[:9])
        else:k=units.get(b,1)
        n=1000*k+value(c)
    return n+int(bool(re.search(r"\bmas de $",q[:m.start()])))
