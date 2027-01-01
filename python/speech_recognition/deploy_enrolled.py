"""Validate enrollment evidence, simulate new ROMs, build and explicitly activate."""
import argparse,json,shutil,subprocess,sys,tempfile
from datetime import datetime
from pathlib import Path
import enrollment as en

ROOT=en.ROOT
BOARD=ROOT/"fpga/personalized"
MODEL={"weights.mem":8944,"bias.mem":136,"multipliers.mem":12,"logadd_lut.mem":4097}
def require(ok,msg):
    if not ok:raise ValueError(msg)
def validate(run):
    receipt=run/"enrollment_receipt.json"
    require(receipt.is_file(),"No enrollment receipt. Record and train before building.")
    r=json.loads(receipt.read_text())
    _,_,_,h,cfg=en.verify(r["speaker"])
    require(h==r["enrollment_manifest_sha256"] and en.hash_file(en.session(r["speaker"])/"plan.json")==r["plan_sha256"],"Enrollment changed; generate new ROMs.")
    require(r["train_count"]==12*(cfg["blocks"]-1) and r["holdout_count"]==12,"Invalid enrollment counts")
    require(set(r["parameter_sha256"])=={"integer_parameters.npz","trained_checkpoint.npz"},"Parameter manifest invalid")
    for name,h in r["parameter_sha256"].items():require(en.hash_file(run/name)==h,f"Changed {name}")
    for folder,k in (("rom","rom_sha256"),("verification","vector_sha256")):
        paths=r[k]
        expected=set(MODEL)|{"layout.json"} if folder=="rom" else {"features.mem","expected.mem","action_logits.mem","device_scores.mem"}
        require(set(paths)==expected,f"Unexpected {folder} file list")
        for name,h in paths.items():require(en.hash_file(run/folder/name)==h,f"Changed {folder}/{name}")
    for name,count in MODEL.items():
        require(len((run/"rom"/name).read_text().splitlines())==count,f"Wrong ROM length: {name}")
    for name,h in r["generic_dsp_sha256"].items():
        require(Path(name).name==name and en.hash_file(en.DSP/name)==h,f"Wrong generic DSP ROM {name}")
    print("PASS: recorded enrollment and new ROM/vector hashes verified.",flush=True)
    return r
def prepare(run,r,simulate_only):
    stage=run/("fpga_sim" if simulate_only else "fpga_build")
    require(not stage.exists(),"Build directory already exists; retain it and choose new run.")
    stage.mkdir()
    for name in ("rtl","constraints","scripts"):shutil.copytree(BOARD/name,stage/name)
    shutil.copytree(run/"rom",stage/"rom");shutil.copytree(run/"verification",stage/"verification")
    for f in en.DSP.glob("*.mem"):shutil.copy2(f,stage/"rom"/f.name)
    shutil.copy2(BOARD/"testbenches/tb_enrolled_model.sv",stage/"verification")
    shutil.copy2(run/"enrollment_receipt.json",stage/"rom/enrollment_receipt.json")
    subprocess.run([sys.executable,str(stage/"scripts/check_enrolled_roms.py")],check=True)
    return stage
def simulate(stage,n):
    with tempfile.TemporaryDirectory(prefix="enrollment-sim-") as tmp:
        subprocess.run(["verilator","--binary","--timing","--top-module","tb_personalized_fusion",f"-GN={n}",
                        "--Mdir",str(Path(tmp)/"obj"),"-j","4","rtl/personalized_fusion_int8.sv","verification/tb_enrolled_model.sv"],
                       cwd=stage,check=True,stdout=subprocess.DEVNULL)
        r=subprocess.run([str(Path(tmp)/"obj/Vtb_personalized_fusion")],cwd=stage,check=True,text=True,capture_output=True)
        print(r.stdout,end="")
        require(f"PASS: {n}/{n} winners" in r.stdout,"RTL regression did not finish.")
        (stage/"verification/enrolled_model_simulation.log").write_text(r.stdout)
def build(run,simulate_only):
    r=validate(run);stage=prepare(run,r,simulate_only);simulate(stage,r["holdout_count"])
    if simulate_only:
        print("Simulation only; no bitstream or active ROM changes.");return
    subprocess.run(["bash","scripts/build_board.sh"],cwd=stage,check=True)
    bit=stage/"bitstream/personalized_trace_diagnostic.bit"
    require(bit.is_file(),"No built bitstream")
    # The existing Tcl fails on negative setup/hold or DRC errors.
    receipt=dict(rom_sha256={f.name:en.hash_file(f) for f in (stage/"rom").iterdir()},
                 bitstream_sha256=en.hash_file(bit),
                 rtl_sha256={f.name:en.hash_file(f) for f in (stage/"rtl").iterdir()},
                 constraint_sha256={f.name:en.hash_file(f) for f in (stage/"constraints").iterdir()},
                 enrollment_receipt_sha256=en.hash_file(run/"enrollment_receipt.json"))
    (run/"build_receipt.json").write_text(json.dumps(receipt,indent=2))
    print("PASS: new routed diagnostic bitstream:",bit)
def activate(run):
    validate(run)
    stage=run/"fpga_build";b=run/"build_receipt.json"
    require(b.is_file(),"No successful build; run build first.")
    r=json.loads(b.read_text())
    require(r["enrollment_receipt_sha256"]==en.hash_file(run/"enrollment_receipt.json"),"Receipt changed")
    for folder,key in (("rom","rom_sha256"),("rtl","rtl_sha256"),("constraints","constraint_sha256")):
        for name,h in r[key].items():
            require(en.hash_file(stage/folder/name)==h,f"Built file changed: {folder}/{name}")
            if folder!="rom":require(en.hash_file(BOARD/folder/name)==h,"Active RTL or constraints changed after build")
    require(en.hash_file(stage/"bitstream/personalized_trace_diagnostic.bit")==r["bitstream_sha256"],"Bitstream changed")
    backup=ROOT.parent/"FPGA-development-archive"/("active_personalized_"+datetime.now().strftime("%Y%m%d_%H%M%S_%f"))
    backup.mkdir(parents=True)
    private=ROOT/"data/model_artifacts/personalized/private";private.mkdir(parents=True,exist_ok=True)
    for folder in ("rom","bitstream"):
        if (BOARD/folder).exists():shutil.copytree(BOARD/folder,backup/folder)
    for name in ("integer_parameters.npz","personalized_fusion_v2.npz"):
        if (private/name).exists():shutil.copy2(private/name,backup/name)
    manifest=BOARD/"SHA256SUMS"
    if manifest.exists():shutil.copy2(manifest,backup/"SHA256SUMS")
    # Copy complete new files, leaving historical physical reports untouched.
    # Preserve and replace existing model-specific parameters and bitstream.
    for f in (stage/"rom").iterdir():
        (BOARD/"rom").mkdir(exist_ok=True);shutil.copy2(f,BOARD/"rom"/f.name)
    (BOARD/"bitstream").mkdir(exist_ok=True)
    for f in (stage/"bitstream").iterdir():shutil.copy2(f,BOARD/"bitstream"/f.name)
    shutil.copy2(run/"integer_parameters.npz",private/"integer_parameters.npz")
    shutil.copy2(run/"trained_checkpoint.npz",private/"personalized_fusion_v2.npz")
    (BOARD/"rom/enrollment_receipt.json").write_text((run/"enrollment_receipt.json").read_text())
    entries=[f"{en.hash_file(f)}  {f.relative_to(BOARD)}" for folder in ("rtl","constraints","rom","scripts","python","testbenches","dsp_roms") for f in sorted((BOARD/folder).glob("*")) if f.is_file()]
    manifest.write_text("\n".join(entries)+"\n")
    (BOARD/"ACTIVE_RUN.txt").write_text(str(run.relative_to(ROOT))+"\n")
    print("PASS: active model ROMs and bitstream replaced; previous files backed up:",backup)
    print("Historical verification reports refer to previous builds; new evidence is under",stage/"verification")
    print("No hardware programmed. Diagnostic only; no actuator authorization.")
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("mode",choices=("validate","simulate","build","activate"));p.add_argument("run",type=Path)
    a=p.parse_args();run=a.run.resolve()
    require(run.is_relative_to(ROOT/"data/personalization/runs"),"Use a local private run directory.")
    if a.mode=="validate":validate(run)
    elif a.mode=="activate":activate(run)
    else:build(run,a.mode=="simulate")
if __name__=="__main__":main()
