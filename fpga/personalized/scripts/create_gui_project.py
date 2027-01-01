#!/usr/bin/env python3
"""Create a private, inspectable Vivado project from a verified enrollment run.

The normal gated non-project build/activation workflow remains authoritative.
GUI RTL copies differ only in ROM paths, which become absolute because project
mode synthesis/elaboration working directories differ from the source tree.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

BOARD = Path(__file__).resolve().parents[1]
ROOT = BOARD.parents[1]
sys.path.insert(0, str(ROOT / "python/speech_recognition"))
import deploy_enrolled as deploy


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path, help="Existing private run printed by training")
    a = parser.parse_args()
    run = a.run.resolve()
    deploy.require(run.is_relative_to(ROOT / "data/personalization/runs"), "Use a local private enrollment run.")
    stage = run / "fpga_gui"
    deploy.require(not stage.exists(), "GUI staging directory already exists; preserve/move it before making another.")
    # Fail before copying anything if the original recording plan, parameters,
    # generic DSP and generated vectors no longer match their receipt.
    receipt = deploy.validate(run)
    vivado = os.environ.get("VIVADO_BIN") or str(Path.home() / "AMDtools/2026.1/Vivado/bin/vivado")
    if not Path(vivado).is_file() and not os.environ.get("VIVADO_BIN"):
        vivado = shutil.which("vivado") or vivado
    resolved_vivado = shutil.which(vivado)
    if not resolved_vivado:
        raise SystemExit("Vivado unavailable; set VIVADO_BIN to the installed executable.")
    vivado = str(Path(resolved_vivado).absolute())
    # Absolute POSIX paths live inside quoted SystemVerilog strings. Refuse
    # unusual path characters that would change string semantics.
    if any(c in str(stage) for c in ('"', '\\', '\n', '\r')):
        raise SystemExit("Unsupported path characters in private GUI stage.")
    stage.mkdir()
    shutil.copytree(BOARD / "constraints", stage / "constraints")
    shutil.copytree(run / "rom", stage / "rom")
    for f in deploy.en.DSP.glob("*.mem"):
        shutil.copy2(f, stage / "rom" / f.name)
    shutil.copy2(run / "enrollment_receipt.json", stage / "rom/enrollment_receipt.json")
    (stage / "scripts").mkdir()
    for name in ("check_enrolled_roms.py", "create_gui_project.tcl"):
        shutil.copy2(BOARD / "scripts" / name, stage / "scripts")
    subprocess.run([sys.executable, str(stage / "scripts/check_enrolled_roms.py")], check=True)
    (stage / "rtl").mkdir()
    hashes = {}
    referenced = set()
    for f in sorted((BOARD / "rtl").iterdir()):
        if f.suffix not in (".v", ".sv"):
            continue
        # Preserve all existing bytes except the exact relative ROM filename tokens.
        raw = f.read_bytes()

        def absolute_rom(match):
            name = match.group(1).decode("ascii")
            dst = stage / "rom" / name
            deploy.require(dst.is_file(), f"Missing referenced ROM {name}")
            referenced.add(name)
            return b'"' + os.fsencode(dst) + b'"'

        data = re.sub(rb'"rom/([A-Za-z0-9_]+\.mem)"', absolute_rom, raw)
        dest = stage / "rtl" / f.name
        dest.write_bytes(data)
        hashes[f.name] = {"original": deploy.en.hash_file(f), "gui_copy": deploy.en.hash_file(dest)}
    expected = set(deploy.MODEL) | set(receipt["generic_dsp_sha256"])
    deploy.require(referenced == expected, f"Unexpected ROM reference set: {referenced ^ expected}")
    (stage / "gui_source_receipt.json").write_text(json.dumps({
        "enrollment_receipt_sha256": deploy.en.hash_file(run / "enrollment_receipt.json"),
        "original_and_gui_rtl": hashes,
        "purpose": "GUI exploration only; not a gated deployment build"
    }, indent=2))
    env = os.environ.copy()
    compat = Path(env.get("VIVADO_COMPAT", str(Path.home()/".local/share/vivado-compat/lib/x86_64-linux-gnu")))
    if compat.is_dir():
        env["LD_LIBRARY_PATH"] = str(compat) + (":" + env["LD_LIBRARY_PATH"] if env.get("LD_LIBRARY_PATH") else "")
    with (stage / "create_gui_project.log").open("x") as log:
        r = subprocess.run([vivado, "-mode", "batch", "-nojournal", "-nolog", "-source",
                            str(stage / "scripts/create_gui_project.tcl"), "-tclargs", str(stage)],
                           cwd=stage, env=env, stdout=log, stderr=subprocess.STDOUT)
    if r.returncode:
        raise SystemExit(f"GUI project creation failed; see {stage/'create_gui_project.log'}")
    project = stage / "project/Personalized_GUI.xpr"
    deploy.require(project.is_file(), "Vivado project not generated")
    print("PASS: GUI project:", project)
    print("Open in Vivado GUI. Private project; no deployment receipt, bitstream or hardware change.")


if __name__ == "__main__":
    main()
