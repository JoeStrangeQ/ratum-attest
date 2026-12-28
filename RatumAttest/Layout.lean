/-
  RatumAttest.Layout — Account layouts, error codes and hash buffers.
-/
import LeanSVM
import Ratum.Core

open LeanSVM
open Ratum.Core

namespace RatumAttest

/- A signer set and the EIP-712 domain it signs under. Its address is derived from a hash of both, so it
    has no owner and can never change. -/
namespace Committee
  /-- `b"RATCOMM1"` -/
  abbrev DISC : UInt64 := 0x314d4d4f43544152
  abbrev SIZE : UInt64 := 276

  /-- `keccak256(domain | n | t | signers)` -/
  abbrev ID      : UInt64 := 8
  abbrev DOMAIN  : UInt64 := 40
  abbrev N       : UInt64 := 72
  abbrev T       : UInt64 := 73
  abbrev COUNT   : UInt64 := 74
  abbrev BUMP    : UInt64 := 75
  /-- Up to 10 addresses of 20 bytes, then zeros. -/
  abbrev SIGNERS : UInt64 := 76
end Committee

/- What a committee signed. Written once, never changed or closed. -/
namespace Result
  /-- `b"RATRSLT1"` -/
  abbrev DISC : UInt64 := 0x31544c5352544152

  abbrev COMMITTEE : UInt64 := 8
  /-- Slot in which it was written. -/
  abbrev SLOT      : UInt64 := 40
  /-- Number of handles, as eight bytes. -/
  abbrev COUNT     : UInt64 := 48
  /-- The handles, then as many outputs, 32 bytes each. -/
  abbrev VALUES    : UInt64 := 56
end Result

/-- Most handles in one result. More would not fit in a transaction with four signatures. -/
abbrev MAX_HANDLES : UInt64 := 8

-- Ratum uses 6000-6007, RatumGate 7000-7010, RatumRequest 8000-8004.
namespace AttErr
  abbrev badData       : UInt64 := 9000
  abbrev badSignerSet  : UInt64 := 9001
  abbrev badAccount    : UInt64 := 9002
  abbrev notSigner     : UInt64 := 9003
  abbrev badSignature  : UInt64 := 9004
  abbrev unknownSigner : UInt64 := 9005
  abbrev noQuorum      : UInt64 := 9006
  /-- The committee already signed something else for the same handles. -/
  abbrev conflict      : UInt64 := 9007
end AttErr

/-! Fixed hash buffers in the zeroed 32 KiB heap. `HASHES` is inside Ratum's arena of 60 signer seed
    buffers, of which this program uses the first; the rest are after the arena. -/
namespace Scratch
  abbrev HASHES : Ptr := 0x300004000 -- 256 bytes
  abbrev BODY   : Ptr := 0x300007e40 -- 96 bytes
  abbrev TMP    : Ptr := 0x300007ea0 -- 72 bytes
  abbrev KEY    : Ptr := 0x300007ee8 -- 64 bytes
  abbrev HASH   : Ptr := 0x300007f28 -- 32 bytes
  abbrev DIGEST : Ptr := 0x300007f48 -- 32 bytes
  abbrev ID     : Ptr := 0x300007f68 -- 32 bytes
end Scratch

/-- Write `keccak256("DecryptionResult(uint256[] handles,bytes[] results)")` at `p`. -/
@[inline] def writeResultTypeHash (p : Ptr) : SolanaM Unit := do
  storeU64 p 0 0xd155acd93d6fa479
  storeU64 p 8 0xb8b219cdd6645fc4
  storeU64 p 16 0x4dc36f20c15520b7
  storeU64 p 24 0x941aadd1ae588b98

end RatumAttest
