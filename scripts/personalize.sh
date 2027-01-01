#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
PYTHON="${PYTHON:-python3}"
export PYTHON
export FEATURE_PYTHON="$PYTHON"
TRAIN_PYTHON="${TRAIN_PYTHON:-$PYTHON}"
mode="${1:-}"; subject="${2:-}"
if [[ -z "$subject" ]]; then
    echo "Usage: $0 {train|all} SPEAKER [--synthetic-cache PATH] or {simulate|build|activate} RUN_DIR"
    exit 2
fi
shift 2
case "$mode" in
  train|all)
    if [[ "$mode" == all ]]; then
       bash scripts/record_enrollment.sh "$subject" --blocks "${BLOCKS:-6}" --port "${PORT:-/dev/ttyUSB1}"
    fi
    bash scripts/verify_enrollment.sh "$subject"
    run="data/personalization/runs/$subject/$(date +%Y%m%d_%H%M%S_%N)"
    "$TRAIN_PYTHON" python/speech_recognition/train_enrolled.py "$subject" "$run" "$@"
    echo "Private run: $run"
    if [[ "$mode" == all ]]; then
        "$PYTHON" python/speech_recognition/deploy_enrolled.py build "$run"
        "$PYTHON" python/speech_recognition/deploy_enrolled.py activate "$run"
    fi
    ;;
  simulate|build|activate)
    "$PYTHON" python/speech_recognition/deploy_enrolled.py "$mode" "$subject"
    ;;
  *) echo "Unknown mode: $mode" >&2; exit 2;;
esac
