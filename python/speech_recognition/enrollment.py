"""User-paced, balanced enrollment and fail-closed PCM/VAD validation."""
import argparse,csv,hashlib,json,random,re,shutil,subprocess,sys,wave
from datetime import datetime,timezone
from pathlib import Path
import numpy as np

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"python/acquisition"))
sys.path.insert(0,str(ROOT/"python/signal_processing"))
from record_personal_enrollment import COMMANDS,FIELDS,ROLE,inspect,check_existing,next_attempt
import normalization as norm
import features,vad

DSP=ROOT/"fpga/personalized/dsp_roms"
CLASSES=tuple(c for c,_ in COMMANDS)
def require(ok,message):
    if not ok:raise ValueError(message)
def hash_file(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def session(speaker):
    require(re.fullmatch(r"[A-Za-z0-9_-]{1,64}",speaker),"Use a nonempty speaker alias (letters/digits/_/-).")
    return ROOT/"data/personalization/enrollment"/speaker
def make_plan(blocks,seed):
    rng=random.Random(seed);out=[]
    for b in range(1,blocks+1):
        rows=list(COMMANDS);rng.shuffle(rows)
        out.extend((b,c,p) for c,p in rows)
    return out
def pcm(path):
    with wave.open(str(path),"rb") as f:b=np.frombuffer(f.readframes(f.getnframes()),np.uint8).reshape(-1,3).astype(np.int64)
    raw=b[:,0]|(b[:,1]<<8)|(b[:,2]<<16)
    return (raw^0x800000)-0x800000
def load_dsp():
    global rs,mfcc
    import verify_rational_resampler as rs
    import verify_mfcc_pipeline as mfcc
    return rs.load_rom(DSP),mfcc.load_roms(DSP)

def feature(path,bank,roms):
    x=pcm(path)
    status,seg=vad.segment(x,rs,features)
    require(status=="SINGLE",f"{path.name}: expected one complete utterance, got {status}")
    a,b=seg[0]
    return features.extract(x[a:b],bank,roms,rs,mfcc,norm)
def config(speaker,blocks,seed,duration):
    require(blocks>=5,"Record at least five balanced blocks (four training, one held-out).")
    require(5<=duration<=15,"Recording duration must be 5–15 seconds.")
    return dict(schema=1,speaker=speaker,blocks=blocks,seed=seed,duration=duration,role=ROLE,
                plan=[list(p) for p in make_plan(blocks,seed)])
def verify(speaker):
    folder=session(speaker);m=folder/"manifest.csv";p=folder/"plan.json"
    require(m.is_file() and p.is_file(),"No completed recording plan/manifest; run enrollment first.")
    cfg=json.loads(p.read_text())
    require(cfg==config(speaker,cfg["blocks"],cfg["seed"],cfg["duration"]),"Invalid or changed recording plan.")
    rows,seen=check_existing(m,ROOT,folder.resolve(),cfg["plan"],speaker,cfg["duration"])
    require(len(rows)==len(cfg["plan"]),f"Incomplete enrollment: {len(rows)}/{len(cfg['plan'])}. Resume recording.")
    bank,roms=load_dsp()
    x=[]
    for r in rows:
        x.append(feature(ROOT/r["wav_path"],bank,roms))
    labels=np.array([CLASSES.index(r["label"]) for r in rows])
    blocks=np.array([int(r["repetition"]) for r in rows])
    require(len(seen)==len(rows),"Duplicate PCM")
    for b in range(1,cfg["blocks"]+1):
        require(np.array_equal(np.bincount(labels[blocks==b],minlength=12),np.ones(12,dtype=int)),"Unbalanced block.")
    print(f"PASS: {len(rows)} accepted recordings, {cfg['blocks']} per command; exact WAV/PCM hashes, legal VAD, unique PCM.",flush=True)
    return np.asarray(x,np.int8),labels,blocks,hash_file(m),cfg
def record(speaker,blocks,seed,duration,port):
    folder=session(speaker);cfg=config(speaker,blocks,seed,duration)
    if folder.exists():
        require(json.loads((folder/"plan.json").read_text())==cfg,"Existing session parameters differ. Resume with same settings or choose a new alias.")
    else:
        folder.mkdir(parents=True)
        (folder/"plan.json").write_text(json.dumps(cfg,indent=2))
        with (folder/"manifest.csv").open("x",newline="") as f:csv.DictWriter(f,fieldnames=FIELDS).writeheader()
    manifest=folder/"manifest.csv"
    rows,seen=check_existing(manifest,ROOT,folder.resolve(),cfg["plan"],speaker,duration)
    bank,roms=load_dsp()
    recorder=ROOT/"python/acquisition/record_fpga_pcm.py"
    player=shutil.which("ffplay")
    print("Program the acquisition bitstream FIRST; disconnect ESP32. Speak ~1 second after Enter. Listen and accept each take.")
    with manifest.open("a",newline="") as f:
        w=csv.DictWriter(f,fieldnames=FIELDS)
        for i,(block,label,phrase) in enumerate(cfg["plan"][len(rows):],len(rows)+1):
            if (i-1)%12==0:print(f"\nBlock {block}/{blocks}: take breaks/change comfortable mic distance between blocks.")
            prefix=f"{speaker}_{label}_b{block}"
            while True:
                print(f"\n{i}/{len(cfg['plan'])}: {phrase}")
                if input("Enter to record; q to pause: ").lower().strip()=="q":return
                sid=f"{prefix}_a{next_attempt(folder,prefix)}";wav=folder/f"{sid}.wav"
                if subprocess.run([sys.executable,str(recorder),str(wav),"--port",port,"--duration",str(duration)]).returncode:continue
                try:
                    info=inspect(wav,duration)
                    require(info["pcm_sha256"] not in seen,"Duplicate PCM")
                    feature(wav,bank,roms)
                except (ValueError,AssertionError,OSError,KeyError) as e:
                    print("Rejected:",e,"; retry.");continue
                print("PCM and VAD PASS. Confirm the phrase by listening.")
                while True:
                    if player:subprocess.run([player,"-v","error","-nodisp","-autoexit",str(wav)])
                    else:print("Listen manually:",wav)
                    ans=input("y accept, n retry, r replay, q pause: ").strip().lower()
                    if ans in ("y","n","q"):break
                if ans=="q":return
                if ans=="n":continue
                w.writerow(dict(sample_id=sid,speaker=speaker,label=label,phrase=phrase,repetition=block,
                    wav_path=str(wav.relative_to(ROOT)),dataset_role=ROLE,recorded_utc=datetime.now(timezone.utc).isoformat(),**info))
                f.flush();seen.add(info["pcm_sha256"]);break
    verify(speaker)
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("mode",choices=("record","verify"));p.add_argument("speaker")
    p.add_argument("--blocks",type=int,default=6);p.add_argument("--seed",type=int,default=2027)
    p.add_argument("--duration",type=float,default=5);p.add_argument("--port",default="/dev/ttyUSB1")
    p.add_argument("--output",type=Path,help="Private validated feature cache")
    a=p.parse_args()
    if a.mode=="record":record(a.speaker,a.blocks,a.seed,a.duration,a.port)
    else:
        x,y,b,h,cfg=verify(a.speaker)
        if a.output:
            with a.output.open("xb") as f:np.savez_compressed(f,x=x,y=y,blocks=b,manifest_hash=np.array(h),config=np.array(json.dumps(cfg)))
if __name__=="__main__":main()
