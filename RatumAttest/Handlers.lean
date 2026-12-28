/-
  RatumAttest.Handlers — Record a committee; record what it signed.
-/
import LeanSVM
import RatumAttest.Evm
import RatumAttest.Create

open LeanSVM
open Ratum.Core

namespace RatumAttest

/-- Validate `Register`'s arguments and return the number of signers. -/
@[noinline] def checkSigners (ctx : Ctx) : SolanaM UInt64 := do
  let len ← Ctx.ixLen ctx
  let d ← Ctx.ixPtr ctx
  SolanaM.require (len >= 35 && (len - 35) % 20 == 0) AttErr.badData
  let count := (len - 35) / 20
  let n ← loadU8 d 33
  let t ← loadU8 d 34
  SolanaM.require (Quorum.validShape count n.toUInt64 t.toUInt64) AttErr.badSignerSet
  Evm.distinct (d + 35) count
  return count

/-- Data: `0 | domain (32) | n | t | signers (20 each)`. Accounts: payer, committee, System.
    Anyone may call it. A committee's address is its content, so registering it again changes nothing. -/
@[noinline] def handleRegister (ctx : Ctx) : SolanaM Unit := do
  let count ← checkSigners ctx
  let d ← Ctx.ixPtr ctx
  Evm.keccak (d + 1) (34 + count * 20) Scratch.ID
  let seeds ← Seeds.newSigner
  Seeds.lit8 seeds 0 7 0x7372656e676973 -- b"signers"
  Seeds.key seeds 1 Scratch.ID
  let bump ← checkAddress ctx seeds 2
  if ← exists_ ctx then return ()
  create ctx 2 (← Seeds.signer seeds 2 bump) Committee.SIZE
  let c := Account.data (← Ctx.acc ctx 1)
  storeU64 c 0 Committee.DISC
  pubkeyCopy (c + Committee.ID) Scratch.ID
  pubkeyCopy (c + Committee.DOMAIN) (d + 1)
  storeU8 c Committee.N (← loadU8 d 33)
  storeU8 c Committee.T (← loadU8 d 34)
  storeU8 c Committee.COUNT count.toUInt8
  storeU8 c Committee.BUMP bump
  memcpy (c + Committee.SIGNERS) (d + 35) (count * 20)

/-- Data pointer of account 2 after checking that it is a committee of this program. -/
@[noinline] def loadCommittee (ctx : Ctx) : SolanaM Ptr := do
  let acc ← Ctx.acc ctx 2
  let owned ← pubkeyEq (Account.owner acc) (← Ctx.programId ctx)
  let len ← Account.dataLen acc
  SolanaM.require (owned && len == Committee.SIZE) AttErr.badAccount
  let c := Account.data acc
  SolanaM.require ((← loadU64 c 0) == Committee.DISC) AttErr.badAccount
  return c

/-- Does `seen` satisfy the quorum rule of committee `c`? -/
@[noinline] def committeeReached (c seen : UInt64) : SolanaM Bool := do
  let n ← loadU8 c Committee.N
  let t ← loadU8 c Committee.T
  let count ← loadU8 c Committee.COUNT
  return Quorum.reached seen n.toUInt64 (count.toUInt64 / n.toUInt64 - 1) t.toUInt64

/-- Bitmask of the positions that signed. Every signature must come from a signer of this committee, as in
    Soda's contract, so all of them are checked: each recovery costs 25,000 CU. -/
def collect (signers count digest sig remaining seen : UInt64) : SolanaM UInt64 := do
  if _h : remaining = 0 then return seen
  else
    let p ← Evm.signerPosition digest sig signers count
    SolanaM.require (p < 64) AttErr.unknownSigner
    collect signers count digest (sig + 65) (remaining - 1) (seen ||| (1 <<< p))
termination_by remaining.toNat
decreasing_by exact Quorum.pred_lt (by assumption)

/-- Do the `total` signatures at `sig` over `digest` satisfy committee `c`? -/
@[noinline] def verify (c digest sig total : UInt64) : SolanaM Bool := do
  let count ← loadU8 c Committee.COUNT
  committeeReached c (← collect (c + Committee.SIGNERS) count.toUInt64 digest sig total 0)

/-- Same `remaining` 32-byte words. -/
def sameWords (a b remaining : UInt64) : SolanaM Bool := do
  if h : remaining = 0 then return true
  else if (← pubkeyEq a b) then sameWords (a + 32) (b + 32) (remaining - 1)
  else return false
termination_by remaining.toNat
decreasing_by exact Quorum.pred_lt h

/-- Leave account 1 holding committee account 2's `k` handles and outputs at `values`: create it, or find
    it already there with the same values. -/
@[noinline] def record (ctx : Ctx) (values k : UInt64) : SolanaM Unit := do
  let committee ← Ctx.acc ctx 2
  Evm.keccak values (k * 32) Scratch.ID
  let seeds ← Seeds.newSigner
  Seeds.lit8 seeds 0 6 0x746c75736572 -- b"result"
  Seeds.key seeds 1 (Account.key committee)
  Seeds.key seeds 2 Scratch.ID
  let bump ← checkAddress ctx seeds 3
  let r := Account.data (← Ctx.acc ctx 1)
  if ← exists_ ctx then
    SolanaM.require (← sameWords (r + Result.VALUES) values (2 * k)) AttErr.conflict
  else
    create ctx 3 (← Seeds.signer seeds 3 bump) (Result.VALUES + 64 * k)
    storeU64 r 0 Result.DISC
    pubkeyCopy (r + Result.COMMITTEE) (Account.key committee)
    storeU64 r Result.SLOT (← Clock.slot)
    storeU64 r Result.COUNT k
    memcpy (r + Result.VALUES) values (64 * k)

/-- Data: `1 | k | handles (32 each) | outputs (32 each) | signatures (65 each)`.
    Accounts: payer, result, committee, System. Anyone may call it. -/
@[noinline] def handleAttest (ctx : Ctx) : SolanaM Unit := do
  let len ← Ctx.ixLen ctx
  let d ← Ctx.ixPtr ctx
  SolanaM.require (len >= 2) AttErr.badData
  let k := (← loadU8 d 1).toUInt64
  SolanaM.require (k > 0 && k <= MAX_HANDLES) AttErr.badData
  let sigs := 2 + 64 * k
  SolanaM.require (len >= sigs && (len - sigs) % 65 == 0) AttErr.badData
  let c ← loadCommittee ctx
  Evm.digest (c + Committee.DOMAIN) (d + 2) (d + 2 + 32 * k) k Scratch.DIGEST
  let ok ← verify c Scratch.DIGEST (d + sigs) ((len - sigs) / 65)
  SolanaM.require ok AttErr.noQuorum
  record ctx (d + 2) k

end RatumAttest
