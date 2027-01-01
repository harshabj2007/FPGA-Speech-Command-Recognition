# Environment setup

This guide prepares the development tools for Linux. The hardware target is the Real Digital Boolean board with Spartan-7 XC7S50-CSGA324-1. Vivado 2026.1 is the verified build version; Python 3.12 is recommended for training. Vivado and device support are installed separately by the user.

## 1. System tools

Install Python 3.12 (including venv), a C++ toolchain, GNU Make, Verilator with SystemVerilog timing support, and optionally FFmpeg/ffplay and Icarus Verilog. For Debian/Ubuntu systems, the normal package manager may offer `build-essential`, `verilator`, `ffmpeg`, `iverilog` and Python venv packages. Available versions and package names vary by distribution; check your package manager. The setup script does not use sudo, alter system Python, install Vivado, install proprietary device files or change USB permissions.

Install Vivado with support for Spartan-7 and its hardware/USB cable drivers. Use the matching settings script or configure the executable path:

```bash
# Example for a local installation; adjust to your installation.
export VIVADO_BIN="$HOME/AMDtools/2026.1/Vivado/bin/vivado"
export PATH="$(dirname "$VIVADO_BIN"):$PATH"
```

For XSim operations, ensure xvlog, xelab and xsim are available. If your OS requires compatible libraries to launch Vivado/XSim, configure the correct `LD_LIBRARY_PATH` for the installed tool version; do not replace system libraries. The existing personalized build/program scripts accept `VIVADO_COMPAT` for an optional local compatibility directory.[^vivado-ncurses]

### Vivado OS compatibility

Check the operating system and installed tool release before selecting libraries:

```bash
cat /etc/os-release
uname -m
vivado -version
```

The following x86-64 Linux releases are listed by AMD for **Vivado 2026.1** (UG973, June 23, 2026). A listed distribution is vendor-supported for Vivado, not necessarily tested by this project's Bash/Python workflow.

| Linux distribution | Version / point release(s) |
|---|---|
| Ubuntu | 22.04.3–22.04.5; 24.04–24.04.3 |
| Red Hat Enterprise Linux (Workstation/Server) | 8.10; 9.4–9.7; 10.0–10.1 |
| AlmaLinux | 8.10; 9.4–9.7; 10.0–10.1 |
| Rocky Linux | 8.10; 9.6–9.7; 10.0–10.1 |
| SUSE Linux Enterprise | 15 SP4, SP6, SP7 |
| Amazon Linux | AL2023 LTS (listed by AMD under Amazon Linux) |

AMD also lists Windows 10 Professional/Enterprise 22H2 and Windows 11 23H2/24H2/25H2 for Vivado 2026.1. Native Windows is **not** a verified execution target of this repository's Linux-specific scripts.

The project's actual verified development environment is **Ubuntu 26.04.1 LTS (x86-64) with Vivado 2026.1**, using a local compatibility-library workaround. Ubuntu 26.04 is not on the 2026.1 vendor-supported list. AMD lists Ubuntu 26.04 for Vivado 2026.2, but this repository has not rerun its FPGA qualification on 2026.2. Prefer a supported OS/tool pairing; if changing tool version, reproduce the tests and timing/DRC reports before using new bitstreams.

Official release-specific references:

- [AMD UG973 — supported operating systems, Vivado 2026.1](https://docs.amd.com/r/2026.1-English/ug973-vivado-release-notes-install-license/Supported-Operating-Systems?contentId=a3HBC3iZBfOJNWiGFOKvJw).
- [AMD UG973 — supported operating systems (2026.2 as accessed January 1, 2027)](https://docs.amd.com/r/en-US/ug973-vivado-release-notes-install-license/Supported-Operating-Systems).

## 2. Python installation (new users)

From project root:

```bash
bash scripts/setup_environment.sh --install
source .venv/bin/activate
export PYTHON="$(command -v python)"
export TRAIN_PYTHON="$PYTHON"
```

The explicit install mode creates a local `.venv` or uses an existing usable one, installs the acquisition dependencies and PyTorch 2.9.1 from the PyTorch CPU wheel index, checks pip consistency and checks dependencies/tools. It needs network/package-index access. Use a dedicated venv; it will install or update packages as required. Set `PYTHON_BOOTSTRAP` to a compatible Python executable if the recommended python3.12 command is not available (the script accepts Python 3.10–3.13 for installation). Platform dependency resolution is not completely locked; the combined fresh installation must be checked on the user's platform.

For existing acquisition and training environments, do **not** reinstall. Set `PYTHON` and `TRAIN_PYTHON` to the existing absolute interpreter paths, then:

```bash
bash scripts/setup_environment.sh --check
```

Check mode verifies imports, a CPU Torch operation and the presence of required executable tools. Optional tools are reported separately. A failure returns nonzero. Correct missing dependencies or tool paths and retry. It does not launch Vivado, test its license, change any existing Python installation or program hardware. It prints shell exports to use (a child script cannot change the caller's environment).

## 3. USB and microphone

Connect the board and microphone according to the [acquisition guide](fpga/acquisition/README.md). Disconnect ESP32 actuators.

```bash
ls -l /dev/serial/by-id/ /dev/ttyUSB* 2>/dev/null
```

Identify the actual USB UART device; `/dev/ttyUSB1` is an example, not guaranteed. If needed, have your system administrator configure the appropriate device permissions. Do not run the recording pipeline as root just to work around access permissions.

Run the [acquisition](fpga/acquisition/README.md) and [personalization](PERSONALIZATION.md) guides next. A successful environment check is not proof of hardware compatibility or physical recognition accuracy.


[^vivado-ncurses]: **Linux compatibility footnote — missing ncurses 5 ABI.** This was observed with Vivado 2026.1 on Ubuntu 26.04.1 LTS. XSim reported `libncurses.so.5: cannot open shared object file`. Launching the Vivado GUI directly also reported the following:

    ```text
    application-specific initialization failed: couldn't load file "libxv_commontasks.so": libncurses.so.5: cannot open shared object file: No such file or directory
    ```

    AMD's 2026.1 UG973 also notes Ubuntu's requirement for `libtinfo.so.5` (Answer Record 76616). A newer ncurses 6 library cannot simply be renamed or symlinked to stand in for the ncurses 5 ABI. Acquire compatible 64-bit libraries from the tool vendor or a trusted distribution package appropriate to the installation; follow the release-specific AMD installation guidance. Do not install arbitrary downloaded binaries or change system library links.

    The project developer already had working `libncurses.so.5` and `libtinfo.so.5` in a private user-local compatibility directory. **If that same directory exists and contains the appropriate libraries**, the following is the exact terminal-scoped workaround verified for XSim and Vivado GUI:

    ```bash
    export VIVADO_COMPAT="$HOME/.local/share/vivado-compat/lib/x86_64-linux-gnu"
    ls -l "$VIVADO_COMPAT"/libncurses.so.5 "$VIVADO_COMPAT"/libtinfo.so.5
    export LD_LIBRARY_PATH="$VIVADO_COMPAT${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

    # RUN must be the private personalized run with the generated GUI project.
    "${VIVADO_BIN:-$HOME/AMDtools/2026.1/Vivado/bin/vivado}" \
        "$RUN/fpga_gui/project/Personalized_GUI.xpr"
    ```

    If either file is missing, do not export an unrelated folder: locate the proper libraries first, including compatible copies already provided by the installed AMD tool. The local directory is not created by the repository. Users on a supported platform whose tools launch normally can skip this workaround. The batch build/program/project-generator scripts set compatibility paths within their own child process; those variables do not persist in subsequent terminal commands, explaining why direct GUI launch can fail even after a successful batch build. Do not globally add obsolete libraries to system loader configuration. This documents a tested local workaround, not vendor support for Ubuntu 26.04.1 with Vivado 2026.1.
