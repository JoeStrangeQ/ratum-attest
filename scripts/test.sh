#!/usr/bin/env bash
# Certified build, proof and axiom audit, then every test: behaviour, model fuzzing, and comparison with Soda's
# deployed Arbitrum contract. PARITY_CASES, FUZZ_STEPS and the matching _SEED variables scale the random parts.
set -euo pipefail
cd "$(dirname "$0")/.."
all() { local status=0 pid; for pid in "$@"; do wait "$pid" || status=1; done; return $status; }

lean() {
  ./scripts/build.sh
  lake env lean tests/lean/CheckAxioms.lean
  ! grep -rnE '\b(sorry|admit|partial|unsafe|implemented_by|extern|axiom|native_decide)\b' RatumAttest/
}
rust() { cargo-build-sbf --manifest-path example/Cargo.toml; cargo test --workspace --no-run; }
lean & a=$!; rust & b=$!
all $a $b
cargo test -q -p ratum-attest-tests --test attest -- --nocapture & a=$!
cargo test -q -p ratum-attest-tests --test fuzz -- --nocapture & b=$!
cargo test -q -p ratum-attest-tests --test parity -- --nocapture & c=$!
all $a $b $c
echo "all checks passed"
