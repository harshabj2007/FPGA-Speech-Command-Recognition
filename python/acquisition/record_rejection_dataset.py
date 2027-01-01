#!/usr/bin/env python3
"""Capture a physical non-command development collection using the FPGA recorder."""
import argparse
import csv
import hashlib
import json
import subprocess
import sys
from datetime import datetime
from pathlib import Path

PROMPTS = [
    ("unsupported", "Turn on light four."),
    ("unsupported", "Turn off fan three."),
    ("unsupported", "Turn on the radio."),
    ("unsupported", "Turn off the heater."),
    ("negated", "Do not turn on light one."),
    ("negated", "Do not turn off fan two."),
    ("negated", "Never turn on light three."),
    ("negated", "Do not turn off the TV."),
    ("ordinary", "I forgot my notebook."),
    ("ordinary", "Is light two on?"),
    ("ordinary", "Where are my keys?"),
    ("ordinary", "There is a book on the table."),
    ("noise", "Remain quiet for the entire recording."),
    ("noise", "Remain quiet for the entire recording, in a separate take."),
    ("noise", "After one second, type normally on the keyboard for two seconds."),
    ("noise", "After one second, rustle a sheet of paper nearby for two seconds."),
]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--speaker",default="harsha")
    p.add_argument("--port",default="/dev/ttyUSB1")
    p.add_argument("--duration",type=float,default=5)
    p.add_argument("--dry-run",action="store_true")
    a=p.parse_args()
    if a.duration < 5: p.error("Use at least 5 seconds.")
    if a.dry_run:
        for i,(cat,prompt) in enumerate(PROMPTS,1): print(f"{i:02d} {cat:12s} {prompt}")
        print("Dry run only; no files or hardware modified.")
        return
    root=Path(__file__).resolve().parents[2]
    recorder=Path(__file__).with_name("record_fpga_pcm.py")
    if not recorder.is_file(): p.error("Copy this script into python/acquisition alongside record_fpga_pcm.py")
    session=datetime.now().strftime("%Y%m%d_%H%M%S")
    directory=root/"data/real_test/audio"/f"rejection_pilot_{session}"
    directory.mkdir(parents=True,exist_ok=False)
    manifest=directory/"manifest.csv"
    fields=("sample_id","speaker","category","label","phrase","wav_path","sha256","pcm_sha256","sample_count","dataset_role")
    with manifest.open("x",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=fields);writer.writeheader();f.flush()
        for i,(category,prompt) in enumerate(PROMPTS,1):
            attempt=0
            while True:
                attempt+=1
                print(f"\nRecording {i}/{len(PROMPTS)} — {category}: {prompt}",flush=True)
                if category!="noise": input("Press Enter when ready. Wait about one second, then speak once.")
                else: input("Press Enter when ready. Follow the noise instruction; do not speak.")
                sid=f"{session}_{category}_{i:02d}_a{attempt}"
                wav=directory/f"{sid}.wav"
                rc=subprocess.run([sys.executable,str(recorder),str(wav),"--port",a.port,"--duration",str(a.duration)]).returncode
                if rc: print("Capture failed; retrying.");continue
                if input("Listen to the recording before accepting. Accept? [Y/n]: ").strip().lower() not in ("","y","yes"):
                    print("Recording excluded from manifest; retrying.");continue
                meta=json.loads(wav.with_suffix(".json").read_text())
                writer.writerow(dict(sample_id=sid,speaker=a.speaker,category=category,label="REJECT",phrase=prompt,
                                     wav_path=str(wav.relative_to(root)),sha256=hashlib.sha256(wav.read_bytes()).hexdigest(),
                                     pcm_sha256=meta["pcm_sha256"],sample_count=meta["sample_count"],dataset_role="physical_negative_development"))
                f.flush();break
    print(f"PASS: {len(PROMPTS)} recordings accepted. Manifest: {manifest}")

if __name__=="__main__":main()
