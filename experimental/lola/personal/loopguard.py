"""Per-answer guard. No cross-session transcript or audio storage."""
import re

def words(s):
    return re.findall(r'\w+',s.casefold())

class Guard:
    def __init__(self,question):
        self.query=words(question)
        q=' '.join(self.query)
        self.literal=bool(re.search(r'\b(?:rep[ií]te\w*|repetir\w*|repite|recita|transcribe|literalmente|traduce|cita textualmente|estribillo)\b',q))
        self.story=not self.literal and 'la historia de ' not in q and bool(re.search(r'\b(?:cu[eé]nta(?:me|nos)?|contar(?:me|nos)?|inventa\w*|narra\w*|escribe\w*)\b.{0,55}\b(?:historia|cuento|relato)\b',q))
        self.request=self.story or bool(re.search(r'\b(?:dime|dame|explica\w*|cu[eé]nta\w*|haz\w*|ay[uú]da\w*|escribe\w*|necesito|quiero|d[ií]me\w*|puedes)\b',q))
        self.last=None
        self.same=0
        self.opening=()

    def loop(self,out):
        w=words(out[-960:])
        # Adjacent cycles only. Lists with distinct entries are not loops.
        for size in range(1,min(32,len(w)//3)+1):
            copies=max(3,(9+size-1)//size)
            if self.literal:copies=max(copies,16)
            if size*copies<=len(w) and w[-size*copies:]==w[-size:]*copies:
                return True
        return False

    def duplicate(self,out,facts):
        if not self.story or self.opening:return False
        tokens=words(out[:350])
        if len(tokens)<10:return False
        self.opening=tuple(tokens[:10])
        previous=facts.get("_recent_stories",[])
        if self.opening in previous:return True
        facts["_recent_stories"]=(previous+[self.opening])[-3:]
        return False

    def reject(self,piece):
        w=words(piece)
        if not w:return False
        self.same=self.same+1 if w==self.last else 1
        self.last=w
        if self.literal:return self.same>15
        if self.same>=(2 if len(w)>=3 else 3):return True
        if self.request and len(self.query)>=3:
            q=' '+' '.join(self.query)+' '
            p=' '+' '.join(w)+' '
            if q in p and len(w)<=len(self.query)+5:return True
            if self.story and re.search(r'\bcu[eé]ntame (?:una |otra )?(?:historia|cuento|relato)\b',p):return True
        return False
