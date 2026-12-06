import struct, sys, numpy as np
from PIL import Image
def load(path):
    d=open(path,'rb').read()
    assert d[:4]==b'BLP2', d[:4]
    typ,enc,ad,ae,mips,w,h=struct.unpack('<IBBBBII',d[4:20])
    offs=struct.unpack('<16I',d[20:84]); sizes=struct.unpack('<16I',d[84:148])
    if enc==3:
        a=np.frombuffer(d[offs[0]:offs[0]+w*h*4],dtype=np.uint8).reshape(h,w,4)
        return a[:,:,[2,1,0,3]].copy()
    raise Exception(f"enc {enc} ae {ae}")
