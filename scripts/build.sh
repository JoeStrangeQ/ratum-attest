#!/usr/bin/env bash
# Compile the Lean program to certified sBPF v3: build/ratum_attest.so
set -euo pipefail
cd "$(dirname "$0")/.."
lake build --quiet --log-level=warning
mkdir -p build
lake exe lean-svm build RatumAttest.Entry RatumAttest.entrypoint -o build/ratum_attest.so --certify | tee build/ratum_attest.log
[[ $(grep -c "CERTIFIED" build/ratum_attest.log) == 3 ]] || { echo "not a certified build" >&2; exit 1; }
