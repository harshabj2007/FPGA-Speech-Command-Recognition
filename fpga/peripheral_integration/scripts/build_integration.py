#!/usr/bin/env python3
"""Build a separate TRC1+PCN2 candidate from a verified enrollment; never activate."""
import argparse
import shutil
import subprocess
import sys
from pathlib import Path
HERE=Path(__file__).resolve().parents[1]
ROOT=HERE.parents[1]
sys.path.insert(0,str(ROOT/"python/speech_recognition"))
import deploy_enrolled as dep

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("run",type=Path)
    a=p.parse_args()
    run=a.run.resolve()
    dep.require(run.is_relative_to(ROOT/"data/personalization/runs"),"Use a private enrollment run")
    r=dep.validate(run)
    stage=run/"fpga_integration"
    dep.require(not stage.exists(),"Integration stage already exists; preserve it and use a fresh stage")
    stage.mkdir()
    for folder in ("rtl","constraints","scripts"):
        shutil.copytree(dep.BOARD/folder,stage/folder)
    for f in (HERE/"rtl").glob("*.sv"):
        shutil.copy2(f,stage/"rtl"/f.name)
    shutil.copytree(run/"rom",stage/"rom")
    shutil.copytree(run/"verification",stage/"verification")
    for f in dep.en.DSP.glob("*.mem"):
        shutil.copy2(f,stage/"rom"/f.name)
    shutil.copy2(run/"enrollment_receipt.json",stage/"rom/enrollment_receipt.json")
    shutil.copy2(dep.BOARD/"testbenches/tb_enrolled_model.sv",stage/"verification")
    with (stage/"constraints/board.xdc").open("a") as f:
        f.write("\n"+(HERE/"constraints/pmod_c.xdc").read_text())
    tcl=stage/"scripts/build_board.tcl"
    text=tcl.read_text()
    dep.require(text.count("-top personalized_trace_top")==1,"Unexpected build top")
    tcl.write_text(text.replace("-top personalized_trace_top","-top personalized_peripheral_top"))
    subprocess.run([sys.executable,str(stage/"scripts/check_enrolled_roms.py")],check=True)
    dep.simulate(stage,r["holdout_count"])
    subprocess.run(["bash","scripts/build_board.sh"],cwd=stage,check=True)
    # Intentionally do not issue the normal activation receipt.
    bit=stage/"bitstream/personalized_trace_diagnostic.bit"
    dep.require(bit.is_file(),"No built bitstream")
    print("PASS: separately routed integration diagnostic bitstream:",bit)
    print("Review reports; no active model replaced or FPGA programmed. No actuator authorization.")
if __name__=="__main__": main()
