/-
  RatumAttest.Create — Create an account at an address derived from what it will hold.
-/
import LeanSVM
import RatumAttest.Layout

open LeanSVM
open Ratum.Core

namespace RatumAttest

namespace SystemCpi

/-- `transfer(from -> to, lamports)`; `from` signed the transaction. -/
@[noinline] def transfer (program src dst : AccountView) (lamports : UInt64) : SolanaM Unit := do
  let l ← CpiList.new
  CpiList.set l 0 src true true
  CpiList.set l 1 dst true false
  let data ← stackAlloc 16
  storeU32 data 0 2
  storeU64 data 4 lamports
  Ratum.Core.Cpi.invoke (Account.key program) l 2 data 12 0 0

/-- `allocate(acc, space)`, signed by the PDA seeds at `signer`. -/
@[noinline] def allocate (program acc : AccountView) (space signer : UInt64) : SolanaM Unit := do
  let l ← CpiList.new
  CpiList.set l 0 acc true true
  let data ← stackAlloc 16
  storeU32 data 0 8
  storeU64 data 4 space
  Ratum.Core.Cpi.invoke (Account.key program) l 1 data 12 signer 1

/-- `assign(acc, owner)`, signed by the PDA seeds at `signer`. -/
@[noinline] def assign (program acc : AccountView) (owner signer : UInt64) : SolanaM Unit := do
  let l ← CpiList.new
  CpiList.set l 0 acc true true
  let data ← stackAlloc 40
  storeU32 data 0 1
  pubkeyCopy (data + 4) owner
  Ratum.Core.Cpi.invoke (Account.key program) l 1 data 36 signer 1

end SystemCpi

/-- Account 1 must be the PDA of the first `n` of `seeds`. Returns its bump. -/
@[noinline] def checkAddress (ctx : Ctx) (seeds n : UInt64) : SolanaM UInt8 := do
  let bump ← Pda.find seeds n (← Ctx.programId ctx)
  SolanaM.require (← pubkeyEq (Account.key (← Ctx.acc ctx 1)) (Seeds.out seeds)) AttErr.badAccount
  return bump

/-- Is account 1 already ours? Only this program can make it so, and it never closes an account. -/
@[noinline] def exists_ (ctx : Ctx) : SolanaM Bool := do
  pubkeyEq (Account.owner (← Ctx.acc ctx 1)) (← Ctx.programId ctx)

/-- Create account 1 with `size` zero bytes, paid for by account 0; `system` is the System program's index.
    Transfer, allocate and assign, so lamports sent to the address early cannot block creation. -/
@[noinline] def create (ctx : Ctx) (system signer size : UInt64) : SolanaM Unit := do
  let payer ← Ctx.acc ctx 0
  let acc ← Ctx.acc ctx 1
  let system ← Ctx.acc ctx system
  SolanaM.require (← Account.isSigner payer) AttErr.notSigner
  SolanaM.require (← Ids.isSYSTEM (Account.key system)) AttErr.badAccount
  let need ← Rent.minimumBalance size
  let have_ ← Account.lamports acc
  if need > have_ then
    SystemCpi.transfer system payer acc (need - have_)
  SystemCpi.allocate system acc size signer
  SystemCpi.assign system acc (← Ctx.programId ctx) signer

end RatumAttest
