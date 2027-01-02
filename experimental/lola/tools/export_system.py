"""Offline build step. Compute only the immutable system state, with no input stream."""
import sys,os
from pathlib import Path
if len(sys.argv)!=3:
    raise SystemExit("Usage: export_system.py VERIFIED_BASELINE_PROFILE NEW_OUTPUT_DIRECTORY")
os.umask(0o077)
dest=Path(sys.argv[2]).resolve()
dest.mkdir(mode=0o700,exist_ok=False)
root=Path(sys.argv[1]).resolve()
sys.path[:0]=[str(root/'app'),str(root/'env/lib/python3.12/site-packages')]
import lm
import mlx.core as mx
out=dest/'system.safetensors'
print('layers',len(lm.cache))
weights={}
for i,c in enumerate(lm.cache):
    if hasattr(c,'cache'):
        a,b=c.cache
        assert c.left_padding is None and c.lengths is None
    else:
        a,b=c.keys[:,:,:c.offset,:],c.values[:,:,:c.offset,:]
        print('kv',c.offset,a.shape)
    if i<4:print(type(c).__name__,a.shape,b.shape,a.dtype,b.dtype)
    weights[str(i)+'.a']=a
    weights[str(i)+'.b']=b
mx.save_safetensors(str(out),weights,{'system':lm.system})
print(len(weights),out.stat().st_size)
