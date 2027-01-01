import argparse,json,time,wave,hashlib
from pathlib import Path
from pcm_protocol import Decoder

def main():
    import serial
    p=argparse.ArgumentParser(); p.add_argument('output',type=Path); p.add_argument('--port',default='/dev/ttyUSB1'); p.add_argument('--duration',type=float,default=5); a=p.parse_args()
    if not 0<a.duration<=600: p.error('duration must be in (0,600]')
    out=a.output; meta=out.with_suffix('.json'); partial=out.with_suffix('.partial.wav')
    if out.suffix!='.wav' or any(x.exists() for x in (out,meta,partial)): p.error('choose a new .wav path')
    out.parent.mkdir(parents=True,exist_ok=True)
    target=round(a.duration*100000000/2048); pcm=bytearray(); d=Decoder(); prev=None; first=None; startup=None
    with serial.Serial(a.port,2000000,timeout=.2,exclusive=True) as s:
        s.reset_input_buffer(); deadline=time.monotonic()+a.duration+10
        while len(pcm)//3<target:
            if time.monotonic()>deadline: raise RuntimeError('capture timeout; no recording saved')
            for seq,index,dropped,flags,payload in d.feed(s.read(4096)):
                if dropped or flags: raise RuntimeError('FPGA overflow or sample gap; no recording saved')
                if prev is None: first=index; startup=(d.invalid,d.discarded)
                elif (seq,index)!=((prev[0]+1)&0xffffffff,prev[1]+256) or startup!=(d.invalid,d.discarded): raise RuntimeError('transport discontinuity; no recording saved')
                prev=(seq,index); pcm.extend(payload)
                if len(pcm)//3>=target: break
    pcm=pcm[:target*3]
    with wave.open(str(partial),'wb') as w:
        w.setnchannels(1); w.setsampwidth(3); w.setframerate(48828); w.writeframes(pcm)
    info=dict(sample_count=target,first_sample_index=first,nominal_rate_numerator=100000000,nominal_rate_denominator=2048,wav_rate=48828,pcm_sha256=hashlib.sha256(pcm).hexdigest(),startup_invalid_candidates=startup[0],startup_discarded_bytes=startup[1],port=a.port)
    with meta.open('x') as f: json.dump(info,f,indent=2)
    partial.rename(out); print('PASS:',out,info)
if __name__=='__main__': main()
