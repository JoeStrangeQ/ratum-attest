/-
  RatumAttest.Quorum — Soda's signer-counting rule as pure functions.

  The signer list holds every operator key first and Soda's `n` keys last. In each block entry `i`
  belongs to evaluator `i % n`, so evaluator `e` has operators at `e, e + n, …` (`per` of them) and
  its Soda key at `per * n + e`. `seen` is a bitmask of the positions that signed.
-/
import LeanSVM

open LeanSVM

namespace RatumAttest.Quorum

theorem pred_lt {r : UInt64} (h : ¬ r = 0) : (r - 1).toNat < r.toNat := by
  have h1 : (1 : UInt64).toNat = 1 := rfl
  have hpos : 0 < r.toNat := by
    have hne : r.toNat ≠ 0 := fun hz => h (UInt64.toNat_inj.mp (by rw [hz]; rfl))
    omega
  rw [UInt64.toNat_sub_of_le, h1]
  · omega
  · exact UInt64.le_iff_toNat_le.mpr (by rw [h1]; omega)

/-- Bit `p` of `seen`. -/
@[inline] def bit (seen p : UInt64) : UInt64 := (seen >>> p) &&& 1

/-- 1 when `remaining` positions `p, p + n, …` all signed, else 0. -/
def operators (seen n p remaining : UInt64) : UInt64 :=
  if h : remaining = 0 then 1
  else if bit seen p == 0 then 0
  else operators seen n (p + n) (remaining - 1)
termination_by remaining.toNat
decreasing_by exact pred_lt h

/-- Over evaluators `n - remaining … n - 1`: how many are complete, plus `2^32` for each complete
    one whose Soda key signed. -/
def tally (seen n per remaining acc : UInt64) : UInt64 :=
  if _h : remaining = 0 then acc
  else
    let e := n - remaining
    let full := operators seen n e per
    tally seen n per (remaining - 1) (acc + full + ((full * bit seen (per * n + e)) <<< 32))
termination_by remaining.toNat
decreasing_by exact pred_lt (by assumption)

/-- At least `t` complete evaluators, one of them with its Soda signature. -/
@[inline] def reached (seen n per t : UInt64) : Bool :=
  let r := tally seen n per n 0
  (r &&& 0xffffffff) >= t && (r >>> 32) > 0

/-- Largest signer set a committee can hold. -/
abbrev MAX_SIGNERS : UInt64 := 10

/-- Shape rules for a signer set, as Soda's contract applies them: whole blocks, at least one operator
    key per evaluator besides its Soda key, and a threshold above half. Addresses are checked separately. -/
@[inline] def validShape (count n t : UInt64) : Bool :=
  n > 0 && t <= n && 2 * t > n && count <= MAX_SIGNERS &&
  count % n == 0 && count >= 2 * n

end RatumAttest.Quorum
