/-
  RatumAttest.Entry — Solana entrypoint. The first instruction byte selects the handler.
-/
import LeanSVM
import RatumAttest.Handlers

open LeanSVM
open Ratum.Core

namespace RatumAttest

@[noinline] def dispatch (ctx : Ctx) (tag : UInt8) : SolanaM Unit := do
  if tag == 0 then
    log "Instruction: Register"
    handleRegister ctx
  else if tag == 1 then
    log "Instruction: Attest"
    handleAttest ctx
  else SolanaM.fail AttErr.badData

def entrypoint (input : Ptr) : SolanaM Unit := do
  let ctx ← Ctx.parse input
  SolanaM.require ((← Ctx.ixLen ctx) >= 1) AttErr.badData
  dispatch ctx (← loadU8 (← Ctx.ixPtr ctx) 0)

end RatumAttest
