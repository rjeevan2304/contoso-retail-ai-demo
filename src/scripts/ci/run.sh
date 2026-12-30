#!/usr/bin/env bash
# run.sh [--retry COUNT DELAY_SECONDS] command...   A fresh Azure sign-in, then the command (every step is safe to repeat).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
count=1; delay=0
if [[ "${1:-}" == "--retry" ]]; then count=$2; delay=$3; shift 3; fi
for ((n = 1; n <= count; n++)); do
  bash "$here/login.sh" || exit 1
  "$@"; code=$?
  if [[ $code -eq 0 ]]; then exit 0; fi
  if ((n < count)); then echo "::warning::Attempt $n of $count failed (exit $code). Retrying in $delay s."; sleep "$delay"; fi
done
exit "$code"
