#!/usr/bin/env python3
"""Collect a preregistered 120-command independent physical test.
Ten randomized complete blocks; pinned V2 checkpoint; no VAD/ASR screening.
Only transport corruption or a known incorrect spoken prompt may be retaken.
Keep the test separate from enrollment and never tune the frozen model on it.
"""
import argparse,csv,hashlib,json,random,re,shutil,subprocess,sys,tempfile,wave
from datetime import datetime,timezone
from pathlib import Path
import numpy as np

COMMANDS=(
    ("LIGHT1_ON","Turn on light one"),("LIGHT1_OFF","Turn off light one"),
    ("LIGHT2_ON","Turn on light two"),("LIGHT2_OFF","Turn off light two"),
    ("LIGHT3_ON","Turn on light three"),("LIGHT3_OFF","Turn off light three"),
    ("FAN1_ON","Turn on fan one"),("FAN1_OFF","Turn off fan one"),
    ("FAN2_ON","Turn on fan two"),("FAN2_OFF","Turn off fan two"),
    ("TV_ON","Turn on TV"),("TV_OFF","Turn off TV"),
)
ROLE="physical_independent_test"
MODEL_HASH="cbd9a605247cfd01eb36513f5b5fd8fce1ee388a641ba433c6a7a06d6aa1a6c1"
TOTAL=120
FIELDS=("sample_id","speaker","label","phrase","repetition","wav_path","sha256",
        "pcm_sha256","sample_count","dataset_role","recorded_utc","peak_dbfs")
FS=100_000_000/2048

def sha(x):return hashlib.sha256(x).hexdigest()
def plan(seed):
    rng=random.Random(seed);result=[]
    for block in range(1,11):
        rows=list(COMMANDS);rng.shuffle(rows)
        result.extend((block,label,phrase) for label,phrase in rows)
    return result

def inspect(wav,duration):
    info=json.loads(wav.with_suffix(".json").read_text())
    with wave.open(str(wav),"rb") as f:
        if (f.getnchannels(),f.getsampwidth(),f.getframerate(),f.getcomptype())!=(1,3,48828,"NONE"):
            raise ValueError("Not mono 24-bit FPGA PCM WAV")
        n=f.getnframes();raw=f.readframes(n)
    if n!=round(duration*FS) or n!=info["sample_count"] or len(raw)!=3*n:
        raise ValueError("Sample count mismatch")
    if (info["nominal_rate_numerator"],info["nominal_rate_denominator"])!=(100_000_000,2048):
        raise ValueError("Wrong nominal sample rate")
    if sha(raw)!=info["pcm_sha256"]:raise ValueError("PCM checksum mismatch")
    b=np.frombuffer(raw,np.uint8).reshape(-1,3).astype(np.int32)
    x=(b[:,0]|(b[:,1]<<8)|(b[:,2]<<16));x=(x^0x800000)-0x800000
    peak=float(20*np.log10(max(np.max(np.abs(x.astype(np.float64)))/2**23,1e-15)))
    # Silent/clipped captures with valid transport remain test outcomes.
    return dict(sha256=sha(wav.read_bytes()),pcm_sha256=sha(raw),sample_count=n,peak_dbfs=f"{peak:.2f}")

def check_existing(manifest,root,folder,planned,speaker,duration):
    with manifest.open(newline="") as f:
        reader=csv.DictReader(f)
        if tuple(reader.fieldnames or ())!=FIELDS:raise ValueError("Unexpected manifest schema")
        rows=list(reader)
    if len(rows)>len(planned):raise ValueError("Too many manifest rows")
    seen=set()
    for row,(block,label,phrase) in zip(rows,planned):
        if (row["speaker"],row["dataset_role"],row["repetition"],row["label"],row["phrase"])!=(speaker,ROLE,str(block),label,phrase):
            raise ValueError("Manifest does not match saved plan")
        wav=(root/row["wav_path"]).resolve()
        if wav.parent!=folder or wav.stem!=row["sample_id"]:raise ValueError("Unexpected WAV path")
        check=inspect(wav,duration)
        if row["sha256"]!=check["sha256"] or row["pcm_sha256"]!=check["pcm_sha256"] or int(row["sample_count"])!=check["sample_count"]:
            raise ValueError("Accepted recording changed")
        if row["pcm_sha256"] in seen:raise ValueError("Duplicate accepted PCM")
        seen.add(row["pcm_sha256"])
    return rows,seen

def next_attempt(folder,prefix):
    k=1
    while any(folder.glob(f"{prefix}_a{k}.*")):k+=1
    return k

def selftest():
    a=plan(17);assert a==plan(17) and len(a)==TOTAL
    for block in range(1,11):assert {x[1] for x in a if x[0]==block}=={x[0] for x in COMMANDS}
    with tempfile.TemporaryDirectory() as directory:
        root=Path(directory);folder=root/"enroll";folder.mkdir();w=folder/"fake.wav"
        n=round(.01*FS);data=b"".join(int(k-200).to_bytes(3,"little",signed=True) for k in range(n))
        with wave.open(str(w),"wb") as f:f.setnchannels(1);f.setsampwidth(3);f.setframerate(48828);f.writeframes(data)
        w.with_suffix(".json").write_text(json.dumps(dict(sample_count=n,nominal_rate_numerator=100_000_000,nominal_rate_denominator=2048,pcm_sha256=sha(data))))
        info=inspect(w,.01);assert info["sample_count"]==n and info["pcm_sha256"]==sha(data)
        block,label,phrase=a[0];m=folder/"manifest.csv"
        with m.open("x",newline="") as f:
            writer=csv.DictWriter(f,fieldnames=FIELDS);writer.writeheader()
            writer.writerow(dict(sample_id="fake",speaker="test",label=label,phrase=phrase,repetition=block,wav_path="enroll/fake.wav",dataset_role=ROLE,recorded_utc="test",**info))
        rows,seen=check_existing(m,root,folder,a,"test",.01)
        assert len(rows)==1 and len(seen)==1
        assert next_attempt(folder,"sample")==1
        (folder/"sample_a1.partial.wav").touch();assert next_attempt(folder,"sample")==2
        w.with_suffix(".json").write_text("{}")
        try:inspect(w,.01)
        except (ValueError,KeyError):pass
        else:raise AssertionError("Corrupt metadata accepted")
    print("PASS: balanced deterministic blocks, PCM integrity, resume validation, interrupted-attempt protection, corrupt metadata rejected.")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--speaker",default="harsha");p.add_argument("--port",default="/dev/ttyUSB1")
    p.add_argument("--duration",type=float,default=5);p.add_argument("--seed",type=int,default=20270101)
    p.add_argument("--resume",type=Path,help="Resume an existing independent-test directory")
    p.add_argument("--model",type=Path,default=Path("data/model_artifacts/personalized/private/personalized_fusion_v2.npz"))
    p.add_argument("--dry-run",action="store_true");p.add_argument("--self-test",action="store_true")
    a=p.parse_args()
    if a.self_test:selftest();return
    if not 5<=a.duration<=15:p.error("Duration must be 5–15 seconds.")
    if not re.fullmatch(r"[a-zA-Z0-9_-]+",a.speaker):p.error("Use a short speaker alias without spaces.")
    planned=plan(a.seed)
    if a.dry_run:
        for i,(b,l,phrase) in enumerate(planned,1):print(f"{i:02d}  Block {b}  {l:12s} {phrase}")
        print("Dry run: 120 clips total; no serial connection or files created.");return
    root=Path(__file__).resolve().parents[2]
    recorder=Path(__file__).with_name("record_fpga_pcm.py")
    if not recorder.is_file():p.error("Place this script in python/acquisition beside record_fpga_pcm.py.")
    model=(root/a.model).resolve()
    if not model.is_file() or sha(model.read_bytes())!=MODEL_HASH:p.error("Frozen V2 checkpoint missing or hash mismatch. Copy the exact V2 checkpoint first.")
    base=(root/"data/real_test/audio").resolve()
    config=dict(schema=1,speaker=a.speaker,seed=a.seed,duration=a.duration,role=ROLE,checkpoint_sha256=MODEL_HASH,plan=[list(x) for x in planned])
    if a.resume:
        folder=a.resume.resolve()
        if folder.parent!=base or not folder.name.startswith("personal_test_"):p.error("Resume must be an independent-test folder under data/real_test/audio.")
        if json.loads((folder/"plan.json").read_text())!=config:p.error("Resume parameters differ from the original plan (speaker, duration, seed).")
    else:
        session=datetime.now().strftime("%Y%m%d_%H%M%S_%f")
        folder=base/f"personal_test_{session}";folder.mkdir(parents=True,exist_ok=False)
        (folder/"plan.json").write_text(json.dumps(config,indent=2))
        with (folder/"manifest.csv").open("x",newline="") as f:csv.DictWriter(f,fieldnames=FIELDS).writeheader()
    manifest=folder/"manifest.csv";accepted,seen=check_existing(manifest,root,folder,planned,a.speaker,a.duration)
    print("Independent test folder:",folder,flush=True)
    print(f"Accepted {len(accepted)}/120. Resume with --resume '{folder}' if interrupted.")
    player=shutil.which("ffplay")
    with manifest.open("a",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=FIELDS)
        for i,(block,label,phrase) in enumerate(planned[len(accepted):],len(accepted)):
            if i%12==0:
                print("\nBlock",block)
                print("Use a natural speaking voice; normal mic distance." if block%2 else "Take a short break; slightly vary your comfortable mic distance. Keep the same wiring and environment.")
                if input("Press Enter to begin this block or q to save and quit: ").strip().lower()=="q":return
            prefix=f"{folder.name.removeprefix('personal_test_')}_{label}_b{block}"
            while True:
                print(f'\n{i+1}/120 — block {block}: "{phrase}"')
                if input("Enter to start; wait ~1 s then speak once. q to pause: ").strip().lower()=="q":return
                sid=f"{prefix}_a{next_attempt(folder,prefix)}";wav=folder/f"{sid}.wav"
                rc=subprocess.run([sys.executable,str(recorder),str(wav),"--port",a.port,"--duration",str(a.duration)]).returncode
                if rc:print("Capture failed; retrying.");continue
                try:info=inspect(wav,a.duration)
                except (OSError,KeyError,ValueError) as e:print("Integrity check failed:",e,"Retrying.");continue
                if info["pcm_sha256"] in seen:print("Duplicate PCM; retrying.");continue
                print("Checksum PASS. Listen only to confirm that you spoke the prompted command. Do not retake because of audio quality or anticipated recognition.")
                while True:
                    if player:
                        rc=subprocess.run([player,"-v","error","-nodisp","-autoexit",str(wav)]).returncode
                        if rc:print("Playback failed; listen manually:",wav)
                    else:print("Open and listen manually:",wav)
                    answer=input("y = accept, n = wrong spoken prompt only, r = replay, q = pause: ").strip().lower()
                    if answer in ("y","n","q"):break
                    if answer=="r":continue
                    print("Please enter y, n, r or q.")
                if answer=="q":return
                if answer=="n":
                    reason=input("Confirm that you spoke the wrong phrase [type WRONG]: ").strip()
                    if reason!="WRONG":
                        print("Keep acoustically difficult takes; returning to prompt without accepting this attempt.")
                        # Do not discard valid spoken prompts because of audio quality.
                        raise SystemExit("Paused: resume and record this planned prompt; prior attempts retained.")
                    with (folder/"excluded_attempts.csv").open("a",newline="") as rejected:
                        csv.writer(rejected).writerow([sid,"wrong_spoken_prompt"])
                    print("Wrong spoken prompt logged; retrying.");continue
                writer.writerow(dict(sample_id=sid,speaker=a.speaker,label=label,phrase=phrase,repetition=block,
                    wav_path=str(wav.relative_to(root)),dataset_role=ROLE,recorded_utc=datetime.now(timezone.utc).isoformat(),**info))
                f.flush();seen.add(info["pcm_sha256"]);break
    check,seen=check_existing(manifest,root,folder,planned,a.speaker,a.duration)
    assert len(check)==len(seen)==TOTAL
    print("PASS: 120 accepted independent-test clips, 10 per class. Manifest:",manifest)
    print("Keep this dataset private and never use it for model fitting or threshold selection.")
if __name__=="__main__":main()
