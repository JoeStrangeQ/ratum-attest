/-
  RatumAttest.Evm — The Ethereum formats Soda signs with: EIP-712 digests and recoverable secp256k1.
-/
import LeanSVM
import RatumAttest.Layout
import RatumAttest.Quorum

open LeanSVM

namespace RatumAttest.Evm

/-- keccak256 of `len` bytes at `p`. -/
@[noinline] def keccak (p len out : UInt64) : SolanaM Unit := do
  let slice ← stackAlloc 16
  storeU64 slice 0 p
  storeU64 slice 8 len
  let rc ← keccak256 slice 1 out
  SolanaM.require (rc == 0) Err.invalidArgument

/-- Hash each of `remaining` 32-byte outputs at `src` into consecutive words at `dst`. -/
def hashEach (src dst remaining : UInt64) : SolanaM Unit := do
  if h : remaining = 0 then return ()
  else
    keccak src 32 dst
    hashEach (src + 32) (dst + 32) (remaining - 1)
termination_by remaining.toNat
decreasing_by exact Quorum.pred_lt h

/-- EIP-712 digest of `DecryptionResult(handles, outputs)` under `domain`, for `k` 32-byte handles and as
    many 32-byte outputs. An array hashes as its concatenated elements; a `bytes` element hashes to its
    keccak256. -/
@[noinline] def digest (domain handles outputs k out : UInt64) : SolanaM Unit := do
  let body := Scratch.BODY
  let tmp := Scratch.TMP -- 0x19 0x01, domain, struct hash
  writeResultTypeHash body
  keccak handles (k * 32) (body + 32)
  hashEach outputs Scratch.HASHES k
  keccak Scratch.HASHES (k * 32) (body + 64)
  keccak body 96 (tmp + 34)
  storeU8 tmp 0 0x19
  storeU8 tmp 1 0x01
  pubkeyCopy (tmp + 2) domain
  keccak tmp 66 out

/-- Same 20 bytes. -/
@[inline] def sameAddress (a b : Ptr) : SolanaM Bool := do
  let a0 ← loadU64 a 0
  let b0 ← loadU64 b 0
  let a1 ← loadU64 a 8
  let b1 ← loadU64 b 8
  let a2 ← loadU32 a 16
  let b2 ← loadU32 b 16
  pure (a0 == b0 && a1 == b1 && a2 == b2)

/-- Index of `address` among `remaining` signers starting at `p` (index `i`), else 64. -/
def position (address p i remaining : UInt64) : SolanaM UInt64 := do
  if h : remaining = 0 then return 64
  else if (← sameAddress address p) then return i
  else position address (p + 20) (i + 1) (remaining - 1)
termination_by remaining.toNat
decreasing_by exact Quorum.pred_lt h

/-- Recover the signer of `r || s || v` over `digest` and return its position, else 64. -/
@[noinline] def signerPosition (digest signature signers count : UInt64) : SolanaM UInt64 := do
  let v ← loadU8 signature 64
  let id := if v >= 27 then v - 27 else v
  SolanaM.require (id <= 1) AttErr.badSignature
  let key := Scratch.KEY
  let rc ← secp256k1Recover digest id.toUInt64 signature key
  SolanaM.require (rc == 0) AttErr.badSignature
  let hash := Scratch.HASH
  keccak key 64 hash
  position (hash + 12) signers 0 count

/-- Fail unless the signers at `p` are non-zero and pairwise distinct. -/
def distinct (p remaining : UInt64) : SolanaM Unit := do
  if h : remaining = 0 then return ()
  else
    let a ← loadU64 p 0
    let b ← loadU64 p 8
    let c ← loadU32 p 16
    SolanaM.require (!(a == 0 && b == 0 && c == 0)) AttErr.badSignerSet
    let i ← position p (p + 20) 0 (remaining - 1)
    SolanaM.require (i == 64) AttErr.badSignerSet
    distinct (p + 20) (remaining - 1)
termination_by remaining.toNat
decreasing_by exact Quorum.pred_lt h

end RatumAttest.Evm
