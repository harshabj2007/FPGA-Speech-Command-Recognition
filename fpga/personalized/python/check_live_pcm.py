#!/usr/bin/env python3
"""Short, non-actuating microphone integrity check using existing trace packets."""
import argparse
import time
import numpy as np
import serial
from trace_protocol import Decoder

p=argparse.ArgumentParser(description=__doc__)
p.add_argument("--port",default="/dev/ttyUSB1")
a=p.parse_args()
d=Decoder()
with serial.Serial(a.port,2000000,timeout=.1,xonxoff=False,rtscts=False,dsrdtr=False) as ser:
    for phase in ("QUIET","SPEAK"):
        print(f"=== {phase}: 5 seconds ===",flush=True)
        for i in range(5):
            deadline=time.monotonic()+1
            blocks=[]
            while time.monotonic()<deadline:
                for _,pcm,_,_ in d.packets_from(ser.read(8192)):
                    blocks.append(pcm)
            if not blocks:
                print(f"{i+1}: NO PCM PACKETS",flush=True)
                continue
            b=np.frombuffer(b"".join(blocks),np.uint8).reshape(-1,3).astype(np.int32)
            x=(b[:,0]|(b[:,1]<<8)|(b[:,2]<<16))
            x=(x^0x800000)-0x800000
            rms=20*np.log10(max(x.astype(float).std(),1)/8388608)
            stuck=bool(np.all(x==x[0]))
            print(f"{i+1}: {len(x):,} samples | range [{x.min()}, {x.max()}] | AC RMS {rms:.1f} dBFS | -1 {100*np.mean(x==-1):.2f}% | {'CONSTANT SIGNAL' if stuck else 'varying'}",flush=True)
print(f"Packets={d.packets} CRC/format errors={d.invalid} gap packets={d.gaps} dropped samples={d.dropped}")
