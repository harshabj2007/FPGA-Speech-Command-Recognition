import struct,zlib,sys
from pathlib import Path
from pcm_protocol import Decoder,SYNC,HEADER

def packet(seq,index):
    body=HEADER.pack(1,0,256,seq,index,0,0)+b''.join((i-512).to_bytes(3,'little',signed=True) for i in range(index,index+256))
    return SYNC+body+struct.pack('<I',zlib.crc32(body))

def check(raw):
    d=Decoder(); result=[]
    for i in range(0,len(raw),37): result.extend(d.feed(raw[i:i+37]))
    assert len(result)==4 and not d.invalid and not d.discarded and not d.buf
    for i,(seq,index,drop,flags,payload) in enumerate(result):
        assert (seq,index,drop,flags)==(i,i*256,0,0)
        assert payload==packet(i,i*256)[28:796]
    print('PASS: four packets, 1024 signed samples, CRC and continuity')
raw=b''.join(packet(i,i*256) for i in range(4)); check(raw)
bad=bytearray(raw[:800]); bad[100]^=1
d=Decoder(); r=list(d.feed(b'\x00junk'+bad+raw[800:])); assert len(r)==3 and d.invalid==1 and r[0][0]==1
print('PASS: startup garbage and CRC corruption recovery')
if len(sys.argv)>1: check(Path(sys.argv[1]).read_bytes())
