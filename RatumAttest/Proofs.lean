/-
  RatumAttest.Proofs — What every successful call must have satisfied.
-/
import LeanSVM.Verify.Specs
import RatumAttest.Entry

namespace RatumAttest.Proofs

open LeanSVM LeanSVM.Verify
open Ratum.Core

private theorem acc_ok {ctx : Ctx} {i : UInt64} {a : AccountView} {s s' : SvmState}
    (h : Ctx.acc ctx i s = .ok a s') : s' = s := by
  unfold Ctx.acc at h
  obtain ⟨n, s1, h1, h2⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have hs1 : s1 = s := ((loadU64_ok_iff ctx 0 n s s1).mp h1).2
  subst s1
  by_cases hlt : i < n
  · simp only [hlt, ↓reduceIte] at h2
    exact ((loadU64_ok_iff ctx (32 + i * 8) a s s').mp h2).2
  · simp only [hlt, ↓reduceIte] at h2
    exact absurd h2 (by simp [SolanaM.fail])

private theorem loadCommittee_ok {ctx : Ctx} {g : Ptr} {s s' : SvmState}
    (h : loadCommittee ctx s = .ok g s') : s' = s := by
  unfold loadCommittee at h
  obtain ⟨gate, s1, h1, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := acc_ok h1; subst s1
  obtain ⟨pid, s2, h2, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 24 pid s s2).mp h2).2; subst s2
  obtain ⟨o, s3, h3, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((pubkeyEq_ok_iff _ _ o s s3).mp h3).2; subst s3
  obtain ⟨len, s4, h4, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((rawLoadU64_ok_iff _ len s s4).mp h4).2; subst s4
  obtain ⟨_, s5, h5, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((require_ok_iff _ _ _ _ _).mp h5).2; subst s5
  obtain ⟨d, s6, h6, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff _ _ d s s6).mp h6).2; subst s6
  obtain ⟨_, s7, h7, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((require_ok_iff _ _ _ _ _).mp h7).2; subst s7
  exact ((pure_ok_iff _ g s s').mp h).2

/-- **`entrypoint_only_two`**: a successful call ran `Register` or `Attest`. -/
theorem entrypoint_only_two (input : Ptr) (s s' : SvmState)
    (h : entrypoint input s = .ok () s') :
    ∃ ctx s1, handleRegister ctx s1 = .ok () s' ∨ handleAttest ctx s1 = .ok () s' := by
  unfold entrypoint at h
  obtain ⟨ctx, s1, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s2, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s3, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s4, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨tag, s5, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  unfold dispatch at h
  split at h
  · obtain ⟨_, sL, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h; exact ⟨ctx, sL, .inl h⟩
  split at h
  · obtain ⟨_, sL, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h; exact ⟨ctx, sL, .inr h⟩
  · exact absurd h (by simp [SolanaM.fail])

/-- **`committee_is_ours`**: `Attest` only trusts a signer list in an account that this program owns and
    marked as a committee. -/
theorem committee_is_ours (ctx : Ctx) (c : Ptr) (s s' : SvmState)
    (h : loadCommittee ctx s = .ok c s') :
    ∃ (acc : AccountView) (pid : Ptr),
      Ctx.acc ctx 2 s = .ok acc s ∧ Ctx.programId ctx s = .ok pid s ∧ c = Account.data acc ∧
      pubkeyEq (Account.owner acc) pid s = .ok true s ∧
      Account.dataLen acc s = .ok Committee.SIZE s ∧
      loadU64 c 0 s = .ok Committee.DISC s := by
  unfold loadCommittee at h
  obtain ⟨acc, s1, hA, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := acc_ok hA; subst s1
  obtain ⟨pid, s2, hP, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 24 pid s s2).mp hP).2; subst s2
  obtain ⟨o, s3, hO, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((pubkeyEq_ok_iff _ _ o s s3).mp hO).2; subst s3
  obtain ⟨len, s4, hL, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((rawLoadU64_ok_iff _ len s s4).mp hL).2; subst s4
  obtain ⟨_, s5, h5, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨hBoth, this⟩ := (require_ok_iff _ _ _ _ _).mp h5; subst s5
  obtain ⟨disc, s6, hD, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff _ _ disc s s6).mp hD).2; subst s6
  obtain ⟨_, s7, h7, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨hDisc, this⟩ := (require_ok_iff _ _ _ _ _).mp h7; subst s7
  have hc := ((pure_ok_iff _ c s s').mp h).1
  simp only [Bool.and_eq_true, beq_iff_eq] at hBoth hDisc
  obtain ⟨rfl, rfl⟩ := hBoth
  subst hDisc
  subst hc
  exact ⟨acc, pid, hA, hP, rfl, hO, hL, hD⟩

/-- **`attest_end_to_end`**: a successful `Attest` read a committee of this program; the signature check
    accepted the digest of that committee's domain with the submitted handles and outputs; and the last
    step recorded exactly those handles and outputs. -/
theorem attest_end_to_end (ctx : Ctx) (s s' : SvmState) (h : handleAttest ctx s = .ok () s') :
    ∃ (c d len k : UInt64) (sDig sVer : SvmState),
      Ctx.ixLen ctx s = .ok len s ∧ Ctx.ixPtr ctx s = .ok d s ∧
      0 < k ∧ k ≤ MAX_HANDLES ∧ loadCommittee ctx s = .ok c s ∧
      Evm.digest (c + Committee.DOMAIN) (d + 2) (d + 2 + 32 * k) k Scratch.DIGEST s = .ok () sDig ∧
      verify c Scratch.DIGEST (d + (2 + 64 * k)) ((len - (2 + 64 * k)) / 65) sDig = .ok true sVer ∧
      record ctx (d + 2) k sVer = .ok () s' := by
  unfold handleAttest at h
  obtain ⟨len, s1, hLen, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 16 len s s1).mp hLen).2; subst s1
  obtain ⟨d, s2, hD, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 8 d s s2).mp hD).2; subst s2
  obtain ⟨_, s3, h3, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((require_ok_iff _ _ _ _ _).mp h3).2; subst s3
  obtain ⟨b, s4, hK, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU8_ok_iff _ _ b s s4).mp hK).2; subst s4
  obtain ⟨_, s5, h5, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨hRange, this⟩ := (require_ok_iff _ _ _ _ _).mp h5; subst s5
  obtain ⟨_, s6, h6, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((require_ok_iff _ _ _ _ _).mp h6).2; subst s6
  obtain ⟨c, s7, hC, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := loadCommittee_ok hC; subst s7
  obtain ⟨_, sDig, hDig, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨ok, sVer, hV, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s8, h8, hR⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨hOk, this⟩ := (require_ok_iff _ _ _ _ _).mp h8; subst s8
  subst hOk
  simp only [Bool.and_eq_true, decide_eq_true_eq, gt_iff_lt] at hRange
  exact ⟨c, d, len, b.toUInt64, sDig, sVer, hLen, hD, hRange.1, hRange.2, hC, hDig, hV, hR⟩

private theorem sameWords_ok : ∀ (k : Nat) (a b remaining : UInt64) (s s' : SvmState),
    remaining.toNat = k → sameWords a b remaining s = .ok true s' →
    s' = s ∧ ∀ i, i < k →
      readPubkey s (a + UInt64.ofNat (32 * i)) = readPubkey s (b + UInt64.ofNat (32 * i)) := by
  intro k
  induction k with
  | zero =>
    intro a b remaining s s' hk h
    have : remaining = 0 := UInt64.toNat_inj.mp (by simpa using hk)
    subst this; unfold sameWords at h
    exact ⟨by simpa using h, by simp⟩
  | succ k ih =>
    intro a b remaining s s' hk h
    have hne : ¬ remaining = 0 := by rintro rfl; simp at hk
    have h1 : (1 : UInt64) ≤ remaining := UInt64.le_iff_toNat_le.mpr (by simp; omega)
    have hk' : (remaining - 1).toNat = k := by
      rw [UInt64.toNat_sub_of_le _ _ h1]; simp; omega
    unfold sameWords at h
    rw [dite_eq_right hne] at h
    obtain ⟨e, s1, hE, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
    obtain ⟨he, this⟩ := (pubkeyEq_ok_iff _ _ e s s1).mp hE; subst s1
    cases e with
    | false => simp at h
    | true =>
      obtain ⟨hs, hrest⟩ := ih _ _ _ _ _ hk' (by simpa using h)
      refine ⟨hs, fun i hi => ?_⟩
      cases i with
      | zero => simpa using of_decide_eq_true he.symm
      | succ i =>
        have shift : ∀ p : UInt64, p + UInt64.ofNat (32 * (i + 1)) = p + 32 + UInt64.ofNat (32 * i) := by
          intro p
          rw [Nat.mul_succ, UInt64.ofNat_add, UInt64.add_assoc]; congr 1; exact UInt64.add_comm _ _
        rw [shift a, shift b]; exact hrest i (by omega)

private theorem exists_ok {ctx : Ctx} {b : Bool} {s s' : SvmState}
    (h : exists_ ctx s = .ok b s') : s' = s := by
  unfold exists_ at h
  obtain ⟨acc, s1, h1, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := acc_ok h1; subst s1
  obtain ⟨pid, s2, h2, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 24 pid s s2).mp h2).2; subst s2
  exact ((pubkeyEq_ok_iff _ _ b s s').mp h).2

/-- **`record_never_overwrites`**: `record` looks at whether the result account is already this program's.
    If it is, `record` writes nothing more, and succeeds only if every handle and output stored there equals
    the submitted one. -/
theorem record_never_overwrites (ctx : Ctx) (values k : UInt64) (s s' : SvmState)
    (h : record ctx values k s = .ok () s') :
    ∃ (acc : AccountView) (old : Bool) (sX : SvmState),
      Ctx.acc ctx 1 sX = .ok acc sX ∧ exists_ ctx sX = .ok old sX ∧
      (old = true → s' = sX ∧ ∀ i, i < (2 * k).toNat →
        readPubkey sX (Account.data acc + Result.VALUES + UInt64.ofNat (32 * i)) =
          readPubkey sX (values + UInt64.ofNat (32 * i))) := by
  unfold record at h
  obtain ⟨_, s1, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s2, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s3, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s4, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s5, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s6, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, s7, _, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨acc, s8, hA, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := acc_ok hA; subst s8
  obtain ⟨old, s9, hE, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := exists_ok hE; subst s9
  refine ⟨acc, old, s7, hA, hE, ?_⟩
  rintro rfl
  simp only [↓reduceIte] at h
  obtain ⟨same, s10, hS, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨hSame, hs⟩ := (require_ok_iff _ _ _ _ _).mp h
  subst hSame
  obtain ⟨hs', hw⟩ := sameWords_ok _ _ _ _ _ _ rfl hS
  exact ⟨hs.trans hs', hw⟩

/-- Signature `j` of those at `sig` recovered to the signer at position `p`. -/
def SignedBy (signers count digest sig : UInt64) (j : Nat) (p : UInt64) : Prop :=
  ∃ sa sb : SvmState, Evm.signerPosition digest (sig + UInt64.ofNat (65 * j)) signers count sa = .ok p sb

private theorem testBit_or_shift (seen p : UInt64) (hp : p < 64) (i : Nat) :
    (seen ||| (1 <<< p)).toNat.testBit i = true ↔ seen.toNat.testBit i = true ∨ p.toNat = i := by
  have hp' : p.toNat < 64 := UInt64.lt_iff_toNat_lt.mp hp
  simp only [UInt64.toNat_or, Nat.testBit_or, Bool.or_eq_true, UInt64.toNat_shiftLeft,
    Nat.testBit_mod_two_pow, Bool.and_eq_true, Nat.mod_eq_of_lt hp', UInt64.toNat_one,
    Nat.one_shiftLeft, Nat.testBit_two_pow, decide_eq_true_eq]
  constructor
  · rintro (h | h)
    · exact .inl h
    · exact .inr h.2
  · rintro (h | h)
    · exact .inl h
    · exact .inr ⟨by omega, h⟩

/-- When `collect` succeeds, every signature came from a known signer whose bit is now set, and no other
    bit was added. -/
theorem collect_exact (signers count digest : UInt64) :
    ∀ (k : Nat) (sig remaining seen final : UInt64) (s s' : SvmState), remaining.toNat = k →
    collect signers count digest sig remaining seen s = .ok final s' →
    (∀ i : Nat, seen.toNat.testBit i = true → final.toNat.testBit i = true) ∧
    (∀ j, j < k → ∃ p : UInt64, p < 64 ∧ SignedBy signers count digest sig j p ∧
      final.toNat.testBit p.toNat = true) ∧
    ∀ i : Nat, final.toNat.testBit i = true → seen.toNat.testBit i = true ∨
      ∃ (j : Nat) (p : UInt64), j < k ∧ SignedBy signers count digest sig j p ∧ p.toNat = i := by
  intro k
  induction k with
  | zero =>
    intro sig remaining seen final s s' hk h
    have : remaining = 0 := UInt64.toNat_inj.mp (by simpa using hk)
    subst this; unfold collect at h
    have := ((pure_ok_iff _ _ _ _).mp (by simpa using h)).1
    subst this
    exact ⟨fun _ h => h, by simp, fun _ h => .inl h⟩
  | succ k ih =>
    intro sig remaining seen final s s' hk h
    have hne : ¬ remaining = 0 := by rintro rfl; simp at hk
    have h1 : (1 : UInt64) ≤ remaining := UInt64.le_iff_toNat_le.mpr (by simp; omega)
    have hk' : (remaining - 1).toNat = k := by
      rw [UInt64.toNat_sub_of_le _ _ h1]; simp; omega
    unfold collect at h
    rw [dite_eq_right hne] at h
    obtain ⟨p, s1, hP, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
    obtain ⟨_, s2, h2, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
    have hp : p < 64 := of_decide_eq_true ((require_ok_iff _ _ _ _ _).mp h2).1
    obtain ⟨hKeep, hAll, hOnly⟩ := ih _ _ _ _ _ _ hk' h
    have hFirst : SignedBy signers count digest sig 0 p := ⟨s, s1, by simpa using hP⟩
    have hShift : ∀ j q, SignedBy signers count digest (sig + 65) j q →
        SignedBy signers count digest sig (j + 1) q := by
      rintro j q ⟨sa, sb, hS⟩
      refine ⟨sa, sb, ?_⟩
      have : sig + UInt64.ofNat (65 * (j + 1)) = sig + 65 + UInt64.ofNat (65 * j) := by
        rw [Nat.mul_succ, UInt64.ofNat_add, UInt64.add_assoc]; congr 1; exact UInt64.add_comm _ _
      rw [this]; exact hS
    refine ⟨fun i hi => hKeep i ((testBit_or_shift seen p hp i).mpr (.inl hi)), ?_, ?_⟩
    · intro j hj
      cases j with
      | zero => exact ⟨p, hp, hFirst, hKeep _ ((testBit_or_shift seen p hp _).mpr (.inr rfl))⟩
      | succ j =>
        obtain ⟨q, hq, hS, hB⟩ := hAll j (by omega)
        exact ⟨q, hq, hShift j q hS, hB⟩
    · intro i hi
      rcases hOnly i hi with hs | ⟨j, q, hj, hS, hq⟩
      · exact ((testBit_or_shift seen p hp i).mp hs).imp id fun h => ⟨0, p, by omega, hFirst, h⟩
      · exact .inr ⟨j + 1, q, by omega, hShift j q hS, hq⟩

/-- **`verify_sound`**: when the signature check accepts, every submitted signature recovered to a
    signer of the committee, and the positions that signed, and no others, meet the committee's quorum rule. -/
theorem verify_sound (c digest sig total : UInt64) (s s' : SvmState)
    (h : verify c digest sig total s = .ok true s') :
    ∃ (count : UInt8) (final : UInt64) (sR : SvmState),
      loadU8 c Committee.COUNT s = .ok count s ∧ committeeReached c final sR = .ok true s' ∧
      (∀ j, j < total.toNat → ∃ p : UInt64, p < 64 ∧
        SignedBy (c + Committee.SIGNERS) count.toUInt64 digest sig j p ∧ final.toNat.testBit p.toNat = true) ∧
      ∀ i : Nat, final.toNat.testBit i = true → ∃ (j : Nat) (p : UInt64), j < total.toNat ∧
        SignedBy (c + Committee.SIGNERS) count.toUInt64 digest sig j p ∧ p.toNat = i := by
  unfold verify at h
  obtain ⟨count, s1, hC, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU8_ok_iff _ _ count s s1).mp hC).2; subst s1
  obtain ⟨final, sR, hF, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  obtain ⟨_, hAll, hOnly⟩ := collect_exact _ _ _ _ _ _ _ _ _ _ rfl hF
  exact ⟨count, final, sR, hC, h, hAll, fun i hi => (hOnly i hi).resolve_left (by simp)⟩

/-- **`register_shape`**: `Register` succeeds only for a signer set with Soda's shape. -/
theorem register_shape (ctx : Ctx) (s s' : SvmState) (h : handleRegister ctx s = .ok () s') :
    ∃ (d count : UInt64) (n t : UInt8), Ctx.ixPtr ctx s = .ok d s ∧
      loadU8 d 33 s = .ok n s ∧ loadU8 d 34 s = .ok t s ∧
      Quorum.validShape count n.toUInt64 t.toUInt64 = true := by
  unfold handleRegister at h
  obtain ⟨_, _, h, _⟩ := (bind_ok_iff _ _ _ _ _).mp h
  unfold checkSigners at h
  obtain ⟨len, s1, h1, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 16 len s s1).mp h1).2; subst s1
  obtain ⟨d, s2, hD, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU64_ok_iff ctx 8 d s s2).mp hD).2; subst s2
  obtain ⟨_, s3, h3, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((require_ok_iff _ _ _ _ _).mp h3).2; subst s3
  obtain ⟨n, s4, hN, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU8_ok_iff _ _ n s s4).mp hN).2; subst s4
  obtain ⟨t, s5, hT, h⟩ := (bind_ok_iff _ _ _ _ _).mp h
  have := ((loadU8_ok_iff _ _ t s s5).mp hT).2; subst s5
  obtain ⟨_, _, h6, _⟩ := (bind_ok_iff _ _ _ _ _).mp h
  exact ⟨d, _, n, t, hD, hN, hT, ((require_ok_iff _ _ _ _ _).mp h6).1⟩

end RatumAttest.Proofs
