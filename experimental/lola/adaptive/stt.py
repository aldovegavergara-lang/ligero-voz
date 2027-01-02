"""Local full-turn Spanish recognition. Keep the model loaded until session reset."""
import ctypes as c
import json,base64,sys
from pathlib import Path
import numpy as np
folder=Path(__file__).resolve().parent
lib=c.CDLL(str(folder/'tiny.dylib'))
ptr=c.c_void_p
string=c.c_char_p
size=c.c_size_t
def api(name,result,*args):
    f=getattr(lib,'tinyasr_'+name)
    f.argtypes=args
    f.restype=result
    return f
load=api('load_file',ptr,string,string,string,size)
threads=api('set_threads',None,ptr,c.c_uint32)
new=api('file_new',ptr,ptr,string,c.c_uint32,string,size)
push=api('file_push',None,ptr,ptr,size)
finish=api('file_finish',None,ptr)
read=api('file_next',string,ptr)
end=api('file_free',None,ptr)
free=api('free',None,ptr)
class Local:
    model=None
    def __init__(self):
        buf=c.create_string_buffer(512)
        self.model=load(bytes(folder/'es.tzf'),bytes(folder/'silero.onnx'),buf,len(buf))
        if not self.model: raise RuntimeError('ASR model unavailable')
        threads(self.model,3)
    def __del__(self):
        if self.model:
            free(self.model)
            self.model=None
    def run(self,x):
        x=np.ascontiguousarray(x,dtype=np.float32)
        if x.ndim!=1 or not 0<x.size<=464000: raise ValueError()
        buf=c.create_string_buffer(512)
        f=new(self.model,b'es',4,buf,len(buf))
        if not f: raise RuntimeError('ASR initialization failed')
        try:
            push(f,x.ctypes.data,x.size)
            finish(f)
            words=[]
            while (row:=read(f)):
                for w in json.loads(row):
                    words.append(('' if w.get('join') else ' ')+w['text'])
            return dict(text=''.join(words).strip())
        finally:
            end(f)
if __name__ == "__main__":
    model = Local()
    print('{"ready":true}', flush=True)
    for line in sys.stdin:
        req = json.loads(line)
        data = base64.b64decode(req["audio"], validate=True)
        if not 0 < len(data) <= 32000 * 29:
            raise ValueError("Duración no admitida")
        print(
            json.dumps(model.run(np.frombuffer(data, "<i2").astype(np.float32) / 32768)),
            flush=True,
        )
