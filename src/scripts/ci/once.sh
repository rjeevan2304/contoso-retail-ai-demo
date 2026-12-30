#!/usr/bin/env bash
# once.sh STEP command...            Runs a deployment step unless it finished before, then remembers it (state/steps/STEP).
# once.sh --unless STEP command...   Runs the command only while STEP hasn't finished; remembers nothing itself.
# REBUILD=true runs everything again. deploy-cloud-shell.sh uses the same step names, and state.ps1 shares the list.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || exit 1
record=1
if [[ "$1" == "--unless" ]]; then record=0; shift; fi
step=$1; shift
if [[ "${REBUILD:-false}" != "true" && -f "state/steps/$step" ]]; then echo "Already done ($step) - skipped."; exit 0; fi
"$@" || exit $?
if [[ $record -eq 1 ]]; then mkdir -p state/steps && touch "state/steps/$step"; fi
