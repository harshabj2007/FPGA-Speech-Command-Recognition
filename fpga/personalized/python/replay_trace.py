#!/usr/bin/env python3
"""No fitting. Compare captured FPGA result/feature CRC with integer Python."""
import argparse
import json
import sys
import zlib
import wave
from pathlib import Path
import numpy as np

from trace_protocol import Decoder
from read_diagnostic import CLASSES

HERE=Path(__file__).resolve().parents[1]
DEFAULT_PROJECT=HERE.parents[1]


def read_capture(path):
    d=Decoder()
    raw=bytearray()
    events=[]
    with open(path,"rb") as f:
        while block:=f.read(65536):
            for _,pcm,event,_ in d.packets_from(block):
                raw.extend(pcm)
                if event:
                    events.append(event)
    if d.invalid or d.gaps or d.dropped:
        raise ValueError(f"Capture not continuous: invalid={d.invalid} gaps={d.gaps} drops={d.dropped}")
    if d.first_index is None:
        raise ValueError("No valid trace packets")
    b=np.frombuffer(raw,np.uint8).reshape(-1,3).astype(np.int32)
    x=b[:,0]|(b[:,1]<<8)|(b[:,2]<<16)
    return (x^0x800000)-0x800000, d.first_index, events, d


def main():
    p=argparse.ArgumentParser()
    p.add_argument("capture",type=Path)
    p.add_argument("--project",type=Path,default=DEFAULT_PROJECT)
    p.add_argument("--write-wav",action="store_true",help="Write each captured segment as local 24-bit WAV for listening")
    args=p.parse_args()
    sys.path.insert(0,str(args.project/"python/speech_recognition"))
    sys.path.insert(0,str(args.project/"python/signal_processing"))
    import integer_model as integer
    import verify_rational_resampler as rs
    import verify_mfcc_pipeline as mfcc
    import normalization as norm
    import features as evr

    x,first,events,d=read_capture(args.capture)
    bank=rs.load_rom(HERE/"rom")
    roms=mfcc.load_roms(HERE/"rom")
    with np.load(args.project/"data/model_artifacts/personalized/private/integer_parameters.npz",allow_pickle=False) as f:
        params={k:f[k] for k in f.files if k!="provenance"}
    rows=[]
    wav_dir=args.capture.parent/"segment_audio"
    if args.write_wav: wav_dir.mkdir(exist_ok=True)
    for event in events:
        row=dict(event)
        lo,hi=event["begin"]-first,event["end"]-first
        if event["type"]!="DONE":
            row["status"]="NON_DONE"
        elif not 0<=lo<hi<=len(x):
            row["status"]="OUTSIDE_CAPTURE"
        else:
            signal=x[lo:hi]
            row["duration_s"]=len(signal)/48828.125
            if args.write_wav:
                v=signal.astype(np.int32)&0xffffff
                packed=np.stack((v&255,(v>>8)&255,(v>>16)&255),axis=1).astype(np.uint8)
                filename=wav_dir/f"segment_{event['segment_id']:05d}.wav"
                with wave.open(str(filename),"wb") as w:
                    w.setnchannels(1);w.setsampwidth(3);w.setframerate(48828);w.writeframes(packed.tobytes())
                row["wav"]=str(filename)
            try:
                z=evr.extract(signal.astype(np.int64),bank,roms,rs,mfcc,norm)
            except (AssertionError,ValueError) as exc:
                row["status"]="PYTHON_EXTRACTION_ERROR"
                row["error"]=str(exc)
                rows.append(row)
                print(event["segment_id"],row["status"],flush=True)
                continue
            if z is None:
                row["status"]="PYTHON_NO_FEATURE"
            else:
                crc=zlib.crc32(np.asarray(z,np.int8).tobytes())
                winner,scores,action=integer.infer(np.asarray(z)[None,...],params)
                row.update(python_class=CLASSES[int(winner[0])],python_feature_crc32=crc,
                           feature_match=crc==event["feature_crc32"] and event["feature_count"]==768 and not event["feature_index_error"],
                           scores_match=np.array_equal(scores[0],event["device_scores"]),
                           action_match=np.array_equal(action[0],event["action_logits"]))
                row["status"]="MATCH" if row["feature_match"] and row["scores_match"] and row["action_match"] and int(winner[0])==event["winner"] else "MISMATCH"
        rows.append(row)
        print(event["segment_id"],event["command"],row["status"],row.get("python_class",""),flush=True)
    out=args.capture.parent/"replay_comparison.json"
    out.write_text(json.dumps({"samples":len(x),"first_index":first,"packets":d.packets,"events":rows},indent=2))
    print(out)


if __name__=="__main__":
    main()
