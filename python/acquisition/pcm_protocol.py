"""PCM1 fixed packet decoder. All multibyte fields little endian."""
import struct
import zlib
SYNC=b'PCM1'
SIZE=800
HEADER=struct.Struct('<BBHIQII')
class Decoder:
    def __init__(self):
        self.buf=bytearray(); self.discarded=0; self.invalid=0
    def feed(self,data):
        self.buf.extend(data)
        while True:
            i=self.buf.find(SYNC)
            if i<0:
                n=max(0,len(self.buf)-3); self.discarded+=n; del self.buf[:n]; return
            if i:
                self.discarded+=i; del self.buf[:i]
            if len(self.buf)<SIZE: return
            p=bytes(self.buf[:SIZE]); v,flags,n,seq,index,dropped,res=HEADER.unpack_from(p,4)
            if v!=1 or n!=256 or flags&~3 or res or zlib.crc32(p[4:796])!=int.from_bytes(p[796:],'little'):
                self.invalid+=1; self.discarded+=1; del self.buf[:1]; continue
            del self.buf[:SIZE]
            yield seq,index,dropped,flags,p[28:796]
