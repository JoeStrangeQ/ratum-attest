/-
  RatumAttest.QuorumProofs — The compiled quorum loops compute exactly Soda's rule.
-/
import RatumAttest.Quorum

open LeanSVM

namespace RatumAttest.Quorum

/-- Position `p` signed. -/
def signed (seen : UInt64) (p : Nat) : Bool := seen.toNat.testBit p

/-- Every operator of evaluator `e` signed: positions `e, e + n, …`, `per` of them. -/
def complete (seen : UInt64) (n per e : Nat) : Bool :=
  (List.range per).all fun k => signed seen (e + k * n)

/-- Soda's rule: at least `t` complete evaluators, and one of them has its Soda signature. -/
def Rule (seen : UInt64) (n per t : Nat) : Prop :=
  t ≤ ((List.range n).filter (complete seen n per)).length ∧
  ∃ e, e < n ∧ complete seen n per e = true ∧ signed seen (per * n + e) = true

private theorem bit_eq (seen p : UInt64) (hp : p.toNat < 64) :
    bit seen p = if signed seen p.toNat then 1 else 0 := by
  apply UInt64.toNat_inj.mp
  have h : (bit seen p).toNat = seen.toNat / 2 ^ p.toNat % 2 := by
    simp [bit, UInt64.toNat_and, UInt64.toNat_shiftRight, Nat.shiftRight_eq_div_pow,
      Nat.mod_eq_of_lt hp, Nat.and_one_is_mod]
  rw [h]
  unfold signed
  rw [Nat.testBit_eq_decide_div_mod_eq]
  rcases Nat.mod_two_eq_zero_or_one (seen.toNat / 2 ^ p.toNat) with h0 | h1 <;> simp [*]

private theorem operators_eq (seen n : UInt64) : ∀ (r : Nat) (p remaining : UInt64),
    remaining.toNat = r → p.toNat + r * n.toNat < 64 + n.toNat → n.toNat < 64 →
    operators seen n p remaining =
      if (List.range r).all (fun k => signed seen (p.toNat + k * n.toNat)) then 1 else 0 := by
  intro r
  induction r with
  | zero =>
    intro p remaining hr _ _
    have : remaining = 0 := UInt64.toNat_inj.mp (by simpa using hr)
    subst this; unfold operators; simp
  | succ r ih =>
    intro p remaining hr hp hn
    have hne : ¬ remaining = 0 := by rintro rfl; simp at hr
    have hmul : (r + 1) * n.toNat = r * n.toNat + n.toNat := Nat.succ_mul ..
    have hp64 : p.toNat < 64 := by omega
    have h1 : (1 : UInt64) ≤ remaining :=
      UInt64.le_iff_toNat_le.mpr (by simp; omega)
    have hr' : (remaining - 1).toNat = r := by
      rw [UInt64.toNat_sub_of_le _ _ h1]; simp; omega
    have hadd : (p + n).toNat = p.toNat + n.toNat := by
      rw [UInt64.toNat_add]; omega
    unfold operators
    rw [dite_eq_right hne, bit_eq seen p hp64, List.range_succ_eq_map]
    simp only [List.all_cons, List.all_map, Nat.zero_mul, Nat.add_zero]
    by_cases hs : signed seen p.toNat = true
    · rw [ih (p + n) (remaining - 1) hr' (by omega) hn, hadd]
      have : ((fun k => signed seen (p.toNat + k * n.toNat)) ∘ Nat.succ) =
          fun k => signed seen (p.toNat + n.toNat + k * n.toNat) := by
        funext k; simp only [Function.comp, Nat.succ_mul]; congr 1; omega
      rw [this]; simp [hs]
    · simp [hs]

/-- Evaluators that are complete and also have their Soda signature. -/
private def withSoda (seen : UInt64) (n per e : Nat) : Bool :=
  complete seen n per e && signed seen (per * n + e)

private theorem tally_eq (seen n per : UInt64) (hn : n.toNat < 64)
    (hsize : (per.toNat + 1) * n.toNat ≤ 64) : ∀ (r : Nat) (remaining acc : UInt64),
    remaining.toNat = r → r ≤ n.toNat → acc.toNat + r * (2 ^ 32 + 1) < 2 ^ 64 →
    (tally seen n per remaining acc).toNat = acc.toNat +
      ((List.range' (n.toNat - r) r).filter (complete seen n.toNat per.toNat)).length +
      2 ^ 32 * ((List.range' (n.toNat - r) r).filter (withSoda seen n.toNat per.toNat)).length := by
  intro r
  induction r with
  | zero =>
    intro remaining acc hr _ _
    have : remaining = 0 := UInt64.toNat_inj.mp (by simpa using hr)
    subst this; unfold tally; simp
  | succ r ih =>
    intro remaining acc hr hle hacc
    have hrest : acc.toNat + r * (2 ^ 32 + 1) < 2 ^ 64 :=
      Nat.lt_of_le_of_lt (Nat.add_le_add_left (Nat.mul_le_mul_right _ (Nat.le_succ r)) _) hacc
    have hne : ¬ remaining = 0 := by rintro rfl; simp at hr
    have h1 : (1 : UInt64) ≤ remaining := UInt64.le_iff_toNat_le.mpr (by simp; omega)
    have hr' : (remaining - 1).toNat = r := by
      rw [UInt64.toNat_sub_of_le _ _ h1]; simp; omega
    have he : (n - remaining).toNat = n.toNat - (r + 1) := by
      rw [UInt64.toNat_sub_of_le _ _ (UInt64.le_iff_toNat_le.mpr (by omega)), hr]
    have hmul : (per.toNat + 1) * n.toNat = per.toNat * n.toNat + n.toNat := Nat.succ_mul ..
    have hpn : (per * n).toNat = per.toNat * n.toNat := by
      rw [UInt64.toNat_mul]; omega
    have hpos : (per * n + (n - remaining)).toNat = per.toNat * n.toNat + (n.toNat - (r + 1)) := by
      rw [UInt64.toNat_add, hpn, he]; omega
    have hfull : operators seen n (n - remaining) per =
        if complete seen n.toNat per.toNat (n.toNat - (r + 1)) then 1 else 0 := by
      rw [operators_eq seen n per.toNat _ _ rfl (by omega) hn, he]; rfl
    have hsoda := bit_eq seen (per * n + (n - remaining)) (by omega)
    rw [hpos] at hsoda
    have hstep : n.toNat - (r + 1) + 1 = n.toNat - r := by omega
    unfold tally
    rw [dite_eq_right hne]
    simp only [hfull, hsoda, List.range'_succ, hstep, List.filter_cons]
    have h32 : ((1 : UInt64) <<< (32 : UInt64)).toNat = 2 ^ 32 := by decide
    by_cases hc : complete seen n.toNat per.toNat (n.toNat - (r + 1)) = true
    · by_cases hs : signed seen (per.toNat * n.toNat + (n.toNat - (r + 1))) = true
      · have hv : (acc + 1 + ((1 * 1 : UInt64) <<< (32 : UInt64))).toNat = acc.toNat + 1 + 2 ^ 32 := by
          rw [UInt64.toNat_add, UInt64.toNat_add, UInt64.mul_one, h32]
          simp only [UInt64.toNat_one]; omega
        simp only [hc, hs, withSoda, Bool.and_self, ↓reduceIte, List.length_cons]
        rw [ih _ _ hr' (by omega) (by rw [hv]; omega), hv]
        omega
      · have hv : (acc + 1 + ((1 * 0 : UInt64) <<< (32 : UInt64))).toNat = acc.toNat + 1 := by
          have : ((1 * 0 : UInt64) <<< (32 : UInt64)) = 0 := by decide
          rw [this, UInt64.add_zero, UInt64.toNat_add]
          simp only [UInt64.toNat_one]; omega
        simp only [hc, hs, withSoda, Bool.and_false, Bool.false_eq_true, ↓reduceIte, List.length_cons]
        rw [ih _ _ hr' (by omega) (by rw [hv]; omega), hv]
        omega
    · have hv : ∀ b : UInt64, acc + 0 + ((0 * b) <<< (32 : UInt64)) = acc := by
        intro b
        have : (0 : UInt64) <<< (32 : UInt64) = 0 := by decide
        rw [UInt64.zero_mul, this, UInt64.add_zero, UInt64.add_zero]
      simp only [hc, withSoda, Bool.false_and, Bool.false_eq_true, ↓reduceIte, hv]
      exact ih (remaining - 1) acc hr' (Nat.le_of_succ_le hle) hrest

/-- **`reached_iff_rule`**: the compiled check accepts exactly when Soda's rule holds, for every
    signer set of at most 64 keys. -/
theorem reached_iff_rule (seen n per t : UInt64) (hn : n.toNat < 64)
    (hsize : (per.toNat + 1) * n.toNat ≤ 64) :
    reached seen n per t = true ↔ Rule seen n.toNat per.toNat t.toNat := by
  have h := tally_eq seen n per hn hsize n.toNat n 0 rfl (Nat.le_refl _) (by simp; omega)
  rw [Nat.sub_self, ← List.range_eq_range'] at h
  have hC := List.length_filter_le (complete seen n.toNat per.toNat) (List.range n.toNat)
  rw [List.length_range] at hC
  have hS := List.length_filter_le (withSoda seen n.toNat per.toNat) (List.range n.toNat)
  rw [List.length_range] at hS
  generalize hc : ((List.range n.toNat).filter (complete seen n.toNat per.toNat)).length = c at h hC
  generalize hs : ((List.range n.toNat).filter (withSoda seen n.toNat per.toNat)).length = w at h hS
  have hlow : (tally seen n per n 0 &&& 0xffffffff).toNat = c := by
    rw [UInt64.toNat_and, h, show (0xffffffff : UInt64).toNat = 2 ^ 32 - 1 from rfl,
      Nat.and_two_pow_sub_one_eq_mod]
    simp only [UInt64.toNat_zero]; omega
  have hhigh : (tally seen n per n 0 >>> 32).toNat = w := by
    rw [UInt64.toNat_shiftRight, h, show (32 : UInt64).toNat % 64 = 32 from rfl,
      Nat.shiftRight_eq_div_pow]
    simp only [UInt64.toNat_zero]; omega
  have hw : 0 < w ↔ ∃ e, e < n.toNat ∧ complete seen n.toNat per.toNat e = true ∧
      signed seen (per.toNat * n.toNat + e) = true := by
    rw [← hs, List.length_pos_iff_exists_mem]
    simp [List.mem_filter, withSoda]
  unfold reached Rule
  simp only [Bool.and_eq_true, decide_eq_true_eq, ge_iff_le, gt_iff_lt, UInt64.le_iff_toNat_le,
    UInt64.lt_iff_toNat_lt, hlow, hhigh, UInt64.toNat_zero, hc, hw]

/-- A valid shape has a majority threshold and at least one operator key per evaluator. -/
theorem validShape_majority (count n t : UInt64) (hn : n.toNat < 256) (ht : t.toNat < 256)
    (h : validShape count n t = true) :
    0 < n.toNat ∧ t.toNat ≤ n.toNat ∧ n.toNat < 2 * t.toNat ∧ 2 * n.toNat ≤ count.toNat ∧
      count.toNat ≤ 10 ∧ count.toNat % n.toNat = 0 := by
  simp only [validShape, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq, gt_iff_lt, ge_iff_le,
    UInt64.lt_iff_toNat_lt, UInt64.le_iff_toNat_le, UInt64.toNat_mul] at h
  obtain ⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩ := h
  have h5' := congrArg UInt64.toNat h5
  simp only [UInt64.toNat_mod, UInt64.toNat_zero] at h5'
  have e2 : (2 : UInt64).toNat = 2 := rfl
  have e10 : MAX_SIGNERS.toNat = 10 := rfl
  have e0 : (0 : UInt64).toNat = 0 := rfl
  rw [e2] at h3 h6
  rw [e10] at h4
  rw [e0] at h1
  refine ⟨h1, h2, by omega, by omega, h4, h5'⟩

private theorem filter_overlap (p q : Nat → Bool) : ∀ l : List Nat,
    (l.filter p).length + (l.filter q).length ≤ l.length + (l.filter fun e => p e && q e).length
  | [] => by simp
  | a :: l => by
    have := filter_overlap p q l
    cases hp : p a <;> cases hq : q a <;> simp [hp, hq] <;> omega

/-- **`quorums_overlap`**: with a majority threshold, any two accepted sets of signatures share an
    evaluator whose operators all signed both. Two conflicting results therefore need at least one
    evaluator to have signed both. -/
theorem quorums_overlap (a b : UInt64) (n per t : Nat) (hMajority : n < 2 * t)
    (ha : Rule a n per t) (hb : Rule b n per t) :
    ∃ e, e < n ∧ complete a n per e = true ∧ complete b n per e = true := by
  have h := filter_overlap (complete a n per) (complete b n per) (List.range n)
  rw [List.length_range] at h
  have hpos : 0 < ((List.range n).filter fun e => complete a n per e && complete b n per e).length := by
    have := ha.1; have := hb.1; omega
  obtain ⟨e, he⟩ := List.length_pos_iff_exists_mem.mp hpos
  simp only [List.mem_filter, List.mem_range, Bool.and_eq_true] at he
  exact ⟨e, he.1, he.2.1, he.2.2⟩

end RatumAttest.Quorum
