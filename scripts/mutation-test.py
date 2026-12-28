#!/usr/bin/env python3
"""Break the Lean program one check at a time and confirm the test suite notices every time.

  python3 scripts/mutation-test.py

Run scripts/test.sh first. Mutants are compiled in temporary directories against the existing
lean-svm build; the source tree is not modified.
"""
import json, os, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Queue

ROOT = Path(__file__).resolve().parent.parent
WORKERS = 5
# (name, module, original, replacement). Each original must occur exactly once.
MUTANTS = [
    ("quorum not required", "Handlers", "SolanaM.require ok AttErr.noQuorum", "SolanaM.require (ok || true) AttErr.noQuorum"),
    ("unknown signer accepted", "Handlers", "    SolanaM.require (p < 64) AttErr.unknownSigner\n", ""),
    ("last signature skipped", "Handlers", "digest sig total 0)", "digest sig (if total == 0 then 0 else total - 1) 0)"),
    ("repeated signer cancels itself", "Handlers", "(seen ||| (1 <<< p))", "(seen ^^^ (1 <<< p))"),
    ("committee owner not checked", "Handlers", "(owned && len == Committee.SIZE)", "(len == Committee.SIZE)"),
    ("committee size not checked", "Handlers", "(owned && len == Committee.SIZE)", "owned"),
    ("committee type not checked", "Handlers", "  SolanaM.require ((← loadU64 c 0) == Committee.DISC) AttErr.badAccount\n", ""),
    ("conflicting result ignored", "Handlers", "    SolanaM.require (← sameWords (r + Result.VALUES) values (2 * k)) AttErr.conflict\n", "    return ()\n"),
    ("only handles compared on repeat", "Handlers", "values (2 * k))", "values k)"),
    ("result overwritten", "Handlers", "    SolanaM.require (← sameWords (r + Result.VALUES) values (2 * k)) AttErr.conflict\n", "    memcpy (r + Result.VALUES) values (64 * k)\n"),
    ("committee missing from the address", "Handlers", "Seeds.key seeds 1 (Account.key committee)", "Seeds.key seeds 1 Scratch.ID"),
    ("outputs in the address", "Handlers", "Evm.keccak values (k * 32) Scratch.ID", "Evm.keccak values (k * 64) Scratch.ID"),
    ("committee not recorded", "Handlers", "    pubkeyCopy (r + Result.COMMITTEE) (Account.key committee)\n", ""),
    ("slot not recorded", "Handlers", "    storeU64 r Result.SLOT (← Clock.slot)\n", ""),
    ("count not recorded", "Handlers", "    storeU64 r Result.COUNT k\n", ""),
    ("outputs not recorded", "Handlers", "memcpy (r + Result.VALUES) values (64 * k)", "memcpy (r + Result.VALUES) values (32 * k)"),
    ("nine handles allowed", "Handlers", "k <= MAX_HANDLES", "k <= MAX_HANDLES + 1"),
    ("no handles allowed", "Handlers", "k > 0 && ", ""),
    ("trailing signature bytes accepted", "Handlers", " && (len - sigs) % 65 == 0", ""),
    ("trailing signer bytes accepted", "Handlers", " && (len - 35) % 20 == 0", ""),
    ("signer set shape ignored", "Handlers", "  SolanaM.require (Quorum.validShape count n.toUInt64 t.toUInt64) AttErr.badSignerSet\n", ""),
    ("repeated and zero signers allowed", "Handlers", "  Evm.distinct (d + 35) count\n", ""),
    ("last signer missing from the ID", "Handlers", "(34 + count * 20)", "(34 + (count - 1) * 20)"),
    ("domain missing from the ID", "Handlers", "Evm.keccak (d + 1) (34 + count * 20)", "Evm.keccak (d + 33) (2 + count * 20)"),
    ("last signer not stored", "Handlers", "(d + 35) (count * 20)", "(d + 35) ((count - 1) * 20)"),
    ("committee written twice", "Handlers", "  if ← exists_ ctx then return ()\n", ""),
    ("address not checked", "Create", "  SolanaM.require (← pubkeyEq (Account.key (← Ctx.acc ctx 1)) (Seeds.out seeds)) AttErr.badAccount\n", ""),
    ("payer signature not checked", "Create", "  SolanaM.require (← Account.isSigner payer) AttErr.notSigner\n", ""),
    ("System program not checked", "Create", "  SolanaM.require (← Ids.isSYSTEM (Account.key system)) AttErr.badAccount\n", ""),
    ("early lamports charged twice", "Create", "(need - have_)", "need"),
    ("minority threshold allowed", "Quorum", " && 2 * t > n", " && t > 0"),
    ("threshold above the evaluators", "Quorum", " && t <= n", ""),
    ("partial signer block allowed", "Quorum", "  count % n == 0 && ", "  "),
    ("operator-free set allowed", "Quorum", "count >= 2 * n", "true"),
    ("Soda signature optional", "Quorum", " && (r >>> 32) > 0", ""),
    ("threshold off by one", "Quorum", "(r &&& 0xffffffff) >= t", "(r &&& 0xffffffff) + 1 >= t"),
    ("Soda from any evaluator", "Quorum", "((full * bit seen", "((1 * bit seen"),
    ("only first operator checked", "Quorum", "else operators seen n (p + n) (remaining - 1)", "else operators seen n p (remaining - 1)"),
    ("handles not signed over", "Evm", "keccak handles (k * 32) (body + 32)", "keccak outputs (k * 32) (body + 32)"),
    ("only the first handle signed over", "Evm", "keccak handles (k * 32)", "keccak handles 32"),
    ("only the first output signed over", "Evm", "keccak Scratch.HASHES (k * 32)", "keccak Scratch.HASHES 32"),
    ("every output hashed as the first", "Evm", "hashEach (src + 32)", "hashEach src"),
    ("domain not signed over", "Evm", "  pubkeyCopy (tmp + 2) domain\n", ""),
    ("invalid v accepted", "Evm", "  SolanaM.require (id <= 1) AttErr.badSignature\n", ""),
    ("failed recovery ignored", "Evm", "  let rc ← secp256k1Recover digest id.toUInt64 signature key\n  SolanaM.require (rc == 0) AttErr.badSignature\n", "  let _ ← secp256k1Recover digest id.toUInt64 signature key\n"),
    ("address prefix match", "Evm", "pure (a0 == b0 && a1 == b1 && a2 == b2)", "pure (a0 == b0 && a1 == b1 && a2 == a2)"),
    ("duplicate signers allowed", "Evm", "    SolanaM.require (i == 64) AttErr.badSignerSet\n", ""),
    ("zero address allowed", "Evm", "    SolanaM.require (!(a == 0 && b == 0 && c == 0)) AttErr.badSignerSet\n", ""),
]
LIB, MODULES = "RatumAttest", ["Quorum", "Layout", "Evm", "Create", "Handlers", "Entry"]


def lean_path():
    """LEAN_PATH as Lake sets it. Each worker's directory goes first and holds the whole library under
    test, so a mutant never picks up an original module."""
    base = subprocess.run(["lake", "env", "printenv", "LEAN_PATH"], cwd=ROOT, capture_output=True,
                          text=True, check=True).stdout.strip().split(":")
    return [p for p in base if p]


def main():
    source = {m: (ROOT / LIB / f"{m}.lean").read_text() for m in MODULES}
    for name, module, old, _ in MUTANTS:
        if source[module].count(old) != 1:
            sys.exit(f"stale mutant '{name}': original occurs {source[module].count(old)} times")
    shared = lean_path()
    lean = subprocess.run(["lake", "env", "which", "lean"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    tool = ROOT / ".lake/packages/lean-svm/.lake/build/bin/lean-svm"
    out = subprocess.run(["cargo", "test", "-p", "ratum-attest-tests", "--test", "attest", "--test", "parity", "--no-run",
                          "--message-format=json"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
    binaries = [m["executable"] for m in map(json.loads, out.splitlines()) if m.get("executable")]
    assert len(binaries) == 2
    binaries.sort(key=lambda b: "parity" in b)  # the quick one first; most mutants never reach the other
    control = ROOT / ".lake/build/lib/lean" / LIB

    with tempfile.TemporaryDirectory() as tmp:
        dirs = Queue()
        for i in range(WORKERS):
            (Path(tmp) / str(i) / LIB).mkdir(parents=True)
            shutil.copy(ROOT / "lean-toolchain", Path(tmp) / str(i))
            dirs.put(Path(tmp) / str(i))

        def run(mutant):
            name, module, old, new = mutant
            work = dirs.get()
            env = os.environ | {"LEAN_PATH": ":".join([str(work), *shared])}
            try:
                for f in (work / LIB).iterdir():
                    f.unlink()
                first = MODULES.index(module) if module else len(MODULES)
                for m in MODULES[:first]:
                    for f in control.glob(f"{m}.olean*"):
                        shutil.copy(f, work / LIB)
                for m in MODULES[first:]:
                    path = work / LIB / f"{m}.lean"
                    path.write_text(source[m].replace(old, new) if m == module else source[m])
                    r = subprocess.run([lean, f"{LIB}/{m}.lean", "-o", f"{LIB}/{m}.olean"],
                                       cwd=work, env=env, capture_output=True, text=True)
                    if r.returncode:
                        return name, "BUILD FAILED " + r.stdout[-600:]
                r = subprocess.run([tool, "build", f"{LIB}.Entry", f"{LIB}.entrypoint", "-o", "program.so"],
                                   cwd=work, env=env, capture_output=True, text=True)
                if r.returncode:
                    return name, "BUILD FAILED " + (r.stdout + r.stderr)[-600:]
                ok = all(subprocess.run([b], env=os.environ | {"ATTEST_SO": str(work / "program.so"), "PARITY_CASES": "400"},
                                        capture_output=True, timeout=120).returncode == 0 for b in binaries)
                return name, "MISSED" if ok else "caught"
            finally:
                dirs.put(work)

        name, verdict = run(("control", None, "", ""))
        if verdict != "MISSED":  # unmodified program: the suite must pass
            sys.exit(f"the unmodified program does not pass: {verdict}")
        with ThreadPoolExecutor(WORKERS) as pool:
            results = list(pool.map(run, MUTANTS))
    for name, verdict in results:
        print(f"{verdict:8} {name}")
    caught = sum(v == "caught" for _, v in results)
    print(f"{caught} / {len(results)} mutants caught")
    sys.exit(caught != len(results))


if __name__ == "__main__":
    main()
