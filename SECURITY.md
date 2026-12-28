# Security

A self-review by the author, not an audit. Report problems through a private GitHub security advisory.

## What you trust

- **Soda's committee.** If enough evaluators collude, they can sign a false answer or read private inputs. This program
  cannot detect either.
- **The committee address you pin.** Anyone can register any signer set. An address proves only what the set contains.
  Compare it with Soda's contract yourself (`committeeAddress` in `client/solana.mjs`).
- **The compiler's certificate, Lean's kernel, and Solana's runtime.** The build checks that the shipped binary refines
  the Lean source. The proofs assume lean-svm's model of the runtime, including secp256k1 and keccak.

## What is proved in Lean

No `sorry`, and only Lean's standard axioms. Each statement is about a call that succeeded.

| Theorem | Statement |
|---|---|
| `entrypoint_only_two` | only `Register` and `Attest` exist |
| `committee_is_ours` | `Attest` reads signers only from a committee account of this program |
| `attest_end_to_end` | the signature check accepted the digest of the very handles and outputs that were then recorded |
| `verify_sound`, `collect_exact` | every signature was by a committee member, and together they meet the quorum rule |
| `reached_iff_rule` | the bitmask code is exactly Soda's rule: t evaluators complete, one with its Soda signature |
| `quorums_overlap` | two accepted results always share an evaluator |
| `record_never_overwrites` | an existing result is not written, and must equal the submitted one |
| `register_shape` | only well-formed signer sets are registered |

Not proved: that account contents equal the values passed to the memory copies, and that addresses are derived correctly.
Tests cover both.

## What is tested

- Two real results of Soda's from Arbitrum One.
- **Parity.** Soda's deployed verifier bytecode runs beside this program: all 539 committee shapes with up to 10 signers
  and n, t up to 6; 2,012 signer subsets; 20,000 random results with 15 kinds of alteration. No difference.
- **Model fuzzing.** 20,000 random transactions; after each, the accounts it touched must match an independent model.
- **Real rounds.** Soda's mainnet evaluators answered three `PrivateMatch` rooms correctly: yes, no, and equal amounts.
  Simulation cannot check this step. A first deployment, `0x5439cc19e8d6190D6d4FD15050d403E1012049eE`, gave inverted
  answers because Soda's `mux` returns its last argument when the bit is 1. Do not use it.
- **Mutation.** 48 deliberate breaks of the source, all noticed.

## Known limits

- **First answer wins.** If a committee signs two answers for the same handles, whichever arrives first is kept.
- Outputs must be 32 bytes. One result holds 1 to 8 values, and a committee 2 to 10 signers.
- Soda's SDK ignores signatures from unknown signers. This program and Soda's contract refuse them.
- Rent for committees and results is not refundable.
- `PrivateMatch` reveals yes or no. "Yes" tells Bob that the budget is at least his price. Opening many rooms with the
  same budget lets Bob search for it. Participants' wallet addresses are public.
- The example program is for reading, not for use.
