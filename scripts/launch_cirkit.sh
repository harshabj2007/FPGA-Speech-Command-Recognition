#!/usr/bin/env bash
# Linux desktop launcher for the original, manually paced Cirkit bridge.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BRIDGE="$ROOT/python/cirkit_bridge/uart_cirkit_bridge.py"
usage() {
  cat <<'HELP'
Usage: bash scripts/launch_cirkit.sh [--live | --test COMMAND] [--port DEVICE]
       [--url HTTPS_URL] [--terminal EXECUTABLE] [--no-browser] [--check]
Defaults: live, /dev/ttyUSB1, this project's Cirkit share link.
PYTHON selects the acquisition interpreter (or auto-detect). CIRKIT_URL
can select a different Cirkit project URL. CIRKIT_TERMINAL or --terminal
selects a terminal executable explicitly; otherwise use the system default.
--check opens nothing.
HELP
}
# Internal window modes; positional arguments are passed without shell evaluation.
if [[ "${1:-}" == --terminal1 ]]; then
  shift
  run="$1"; py="$2"; shift 2
  cd "$ROOT"
  export FPGA_CIRKIT_SESSION_FILE="$run/session"
  trap 'rm -f -- "$run/session"; rmdir -- "$run" 2>/dev/null || true' EXIT
  echo 'TERMINAL 1 — FPGA/Cirkit bridge'
  echo 'Wait for WebSocket connected in the Cirkit serial monitor.'
  echo 'Then return here and press Enter. Ctrl+C stops the relay.'
  set +e
  "$py" "$BRIDGE" "$@"
  rc=$?
  set -e
  printf '\nBridge exited (status %s). Press Enter to close this window.\n' "$rc"
  read -r _ || true
  exit "$rc"
elif [[ "${1:-}" == --terminal2 ]]; then
  shift
  run="$1"; py="$2"
  cd "$ROOT"
  export FPGA_CIRKIT_SESSION_FILE="$run/session"
  echo 'TERMINAL 2 — Private session credentials'
  echo 'Waiting for Terminal 1 to create its new session...'
  for ((i=0;i<120;i++)); do
    [[ -s "$FPGA_CIRKIT_SESSION_FILE" ]] && break
    [[ -d "$run" ]] || { echo 'Bridge session ended. Restart the launcher.'; exit 1; }
    sleep 0.25
  done
  [[ -s "$FPGA_CIRKIT_SESSION_FILE" ]] || { echo 'No new session. Check Terminal 1, then restart.'; exit 1; }
  echo 'Copy the ONE line below into the freshly restarted Cirkit serial monitor.'
  echo 'Do not share or save it. Send a newline (Enter) in Cirkit.'
  echo
  "$py" "$BRIDGE" --session-input
  echo
  echo 'Wait for WebSocket connected in Cirkit. Then return to Terminal 1 and press Enter.'
  echo 'Press Enter here to clear the visible terminal and close it.'
  read -r _ || true
  printf '\033[2J\033[3J\033[H'
  exit 0
fi
mode=live
command_name=LIGHT1_ON
port="${PORT:-/dev/ttyUSB1}"
url="${CIRKIT_URL:-https://app.cirkitdesigner.com/project/278547bd-b46b-4d09-9ea1-d59be17c03e9}"
terminal_override="${CIRKIT_TERMINAL:-}"
browser=1
check=0
while (($#)); do
  case "$1" in
    --live) mode=live; shift;;
    --test) [[ $# -ge 2 ]] || { usage; exit 2; }; mode=test; command_name="$2"; shift 2;;
    --port) [[ $# -ge 2 ]] || { usage; exit 2; }; port="$2"; shift 2;;
    --url) [[ $# -ge 2 ]] || { usage; exit 2; }; url="$2"; shift 2;;
    --terminal) [[ $# -ge 2 ]] || { usage; exit 2; }; terminal_override="$2"; shift 2;;
    --no-browser) browser=0; shift;;
    --check) check=1; shift;;
    -h|--help) usage; exit 0;;
    *) usage >&2; exit 2;;
  esac
done
[[ "$url" =~ ^https://app\.cirkitdesigner\.com(/|$) ]] || { echo 'Provide an HTTPS Cirkit Designer app/project URL.' >&2; exit 2; }
case "$command_name" in
  LIGHT1_ON|LIGHT1_OFF|LIGHT2_ON|LIGHT2_OFF|LIGHT3_ON|LIGHT3_OFF|FAN1_ON|FAN1_OFF|FAN2_ON|FAN2_OFF|TV_ON|TV_OFF) ;;
  *) echo 'Unknown command.' >&2; exit 2;;
esac
if [[ -z "${PYTHON:-}" ]]; then
  if [[ -x "$ROOT/.venv/bin/python" ]]; then PYTHON="$ROOT/.venv/bin/python"
  elif [[ -x "$HOME/.venvs/scientific/bin/python" ]]; then PYTHON="$HOME/.venvs/scientific/bin/python"
  else PYTHON=python3; fi
fi
py="$(command -v "$PYTHON")" || { echo "Python not found: $PYTHON" >&2; exit 1; }
# Keep the venv interpreter path rather than dereferencing its symlink.
[[ "$py" == /* ]] || py="$PWD/$py"
# xdg-terminal-exec respects the user's XDG default, including desktop
# entry actions such as Ptyxis "new-window". Debian/Ubuntu alternatives
# and older desktops get safe fallbacks. No eval or shell command strings.
terminal=""
terminal_source=""
choose_terminal() {
  local candidate
  if [[ -n "$terminal_override" ]]; then
    terminal="$(command -v "$terminal_override")" || { echo "Requested terminal not found: $terminal_override" >&2; return 1; }
    terminal_source="explicit override"
    return
  fi
  if command -v xdg-terminal-exec >/dev/null && xdg-terminal-exec --print-id >/dev/null 2>&1; then
    terminal="$(command -v xdg-terminal-exec)"
    terminal_source="XDG system default"
    return
  fi
  if [[ -n "${TERMINAL:-}" ]] && command -v "$TERMINAL" >/dev/null; then
    terminal="$(command -v "$TERMINAL")"
    terminal_source="TERMINAL environment"
    return
  fi
  if command -v x-terminal-emulator >/dev/null; then
    terminal="$(command -v x-terminal-emulator)"
    terminal_source="system terminal alternative"
    return
  fi
  local desktop="${XDG_CURRENT_DESKTOP:-}"
  case "${desktop,,}" in
    *kde*) candidate=konsole;;
    *xfce*) candidate=xfce4-terminal;;
    *mate*) candidate=mate-terminal;;
    *lxqt*) candidate=qterminal;;
    *lxde*) candidate=lxterminal;;
    *gnome*|*ubuntu*) candidate=ptyxis;;
    *) candidate="";;
  esac
  if [[ -n "$candidate" ]] && command -v "$candidate" >/dev/null; then
    terminal="$(command -v "$candidate")"
    terminal_source="desktop fallback"
    return
  fi
  for candidate in ptyxis kgx konsole xfce4-terminal gnome-terminal mate-terminal lxterminal qterminal alacritty kitty foot xterm; do
    if command -v "$candidate" >/dev/null; then
      terminal="$(command -v "$candidate")"
      terminal_source="installed-terminal fallback"
      return
    fi
  done
  echo 'No supported graphical terminal found. Set CIRKIT_TERMINAL, or follow the manual Cirkit guide.' >&2
  return 1
}
choose_terminal
printf 'Terminal launcher: %s (%s)\n' "$terminal" "$terminal_source"
if [[ "${terminal##*/}" == xdg-terminal-exec ]]; then
  terminal_id="$("$terminal" --print-id)" || { echo 'No default terminal configured.' >&2; exit 1; }
  printf 'Default desktop terminal: %s\n' "$terminal_id"
fi
open_terminal() {
  local title="$1"; shift
  local -a cmd
  case "${terminal##*/}" in
    xdg-terminal-exec) cmd=("$terminal" --title="$title" --dir="$ROOT" -- "$@");;
    ptyxis) cmd=("$terminal" --new-window --title "$title" --working-directory "$ROOT" -- "$@");;
    gnome-terminal) cmd=("$terminal" --window --title="$title" --working-directory="$ROOT" -- "$@");;
    xfce4-terminal|mate-terminal) cmd=("$terminal" --title="$title" -x "$@");;
    kgx) cmd=("$terminal" -- "$@");;
    konsole) cmd=("$terminal" --workdir "$ROOT" -e "$@");;
    wezterm) cmd=("$terminal" start --always-new-process -- "$@");;
    kitty|foot) cmd=("$terminal" "$@");;
    *) cmd=("$terminal" -e "$@");;  # x-terminal-emulator and -e compatible terminals
  esac
  # Some terminals block until their window closes; start them in parallel.
  (cd "$ROOT" && "${cmd[@]}") &
  local pid=$!
  sleep 0.3
  if ! kill -0 "$pid" 2>/dev/null; then
    wait "$pid"
  fi
}
if ((browser)); then command -v xdg-open >/dev/null || { echo 'xdg-open not found; use --no-browser.' >&2; exit 1; }; fi
"$py" -c 'import serial, cryptography'
"$py" "$BRIDGE" --self-test
if [[ "$mode" == live ]] && [[ ! -c "$port" || ! -r "$port" || ! -w "$port" ]]; then
  if ((check)); then echo "CHECK: live UART not available: $port (required before live launch)."
  else echo "UART not accessible: $port. Connect/program the FPGA or use --test LIGHT1_ON." >&2; exit 1; fi
fi
if ((check)); then echo 'PASS: launcher preflight; no windows, credentials, or network session created.'; exit 0; fi
"$py" "$BRIDGE" --init-key
umask 077
run="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/fpga-cirkit-launch.XXXXXXXX")"
if ((browser)); then
  if ! xdg-open "$url" >/dev/null 2>&1; then
    echo 'Browser could not be opened. Open Cirkit manually, or use --no-browser.' >&2
    rmdir "$run"; exit 1
  fi
fi
args=(--live --port "$port")
[[ "$mode" == live ]] || args=(--test --command "$command_name")
if ! open_terminal "FPGA Cirkit — Terminal 1" bash "$ROOT/scripts/launch_cirkit.sh" --terminal1 "$run" "$py" "${args[@]}"; then
  rmdir "$run" 2>/dev/null || true
  exit 1
fi
if ! open_terminal "FPGA Cirkit — Terminal 2" bash "$ROOT/scripts/launch_cirkit.sh" --terminal2 "$run" "$py"; then
  echo 'Terminal 2 failed to open. Stop Terminal 1 and restart the launcher.' >&2
  exit 1
fi
echo 'Launcher requested both windows. Load the updated sketch, restart simulation, and follow Terminal 2, then Terminal 1.'
