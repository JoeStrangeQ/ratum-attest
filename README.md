# RatumAttest

Use a private result from [Soda Labs](https://www.sodalabs.xyz)' network in any Solana program.

Soda's evaluators compute on encrypted values and sign what they decrypt. This program checks those signatures on
Solana, by the same rules as Soda's contract on Arbitrum, and writes the result to an account that any program can read.
It is written in Lean 4 and compiled to certified sBPF with [lean-svm](https://github.com/aeyakovenko/lean-svm).

It has no owner, no admin key, no fees and no off-chain service of its own.

- Solana program: `Ds4s81AMjtDu249ZPpqYxvoWhjr5Ry2MsW7PXjekJDem` on mainnet, immutable, SHA-256
  `560ae3f678e09b49b626f80e2d0262bcee0d37aa621b94bf15719b05ac3c824d` (`build/ratum_attest.so`)
- Soda's mainnet committee account: `CrziZmsWDRrXmCfLbetfFgdguPdsEyYtpN8C68emXtRm`
- Independent project, not affiliated with Soda Labs. No outside audit: see [SECURITY.md](SECURITY.md).

## Use a result in your program

```rust
// deal.committee and deal.handle were stored before the answer was known.
let answer = ratum_attest_reader::output(result.owner, &result.data, &deal.committee, &deal.handle)
    .ok_or(MyError::NotTheResult)?;            // wrong owner, committee or handle
if ratum_attest_reader::as_u64(answer) == Some(1) { /* agreed */ }
```

There is no CPI. [`reader/`](reader/src/lib.rs) has no dependencies and works with Anchor, Pinocchio or plain Rust.
[`example/`](example/src/lib.rs) is a complete program that uses it. Verifying and using a result fit in one transaction.

Your program must:

1. **Pin the committee and the handle beforehand.** Anyone can have Soda sign some value. Only the handle says which.
2. **Act once.** Results are permanent and can be shown again.
3. **Plan for no answer**, for example with a deadline. Soda may also change its signers, which makes a new committee.

## Instructions

| | Data | Accounts |
|---|---|---|
| `Register` | `0`, domain (32), n, t, signers (20 each, up to 10) | payer (signer), committee, System |
| `Attest` | `1`, k, k handles (32), k outputs (32), signatures (65 each) | payer (signer), result, committee, System |

A committee's address is a hash of its content. A result's address is derived from its committee and its handles. Both
are written once and can never be changed or closed. Repeating a call succeeds and changes nothing. One result holds up
to 8 values. `Attest` uses about 110,000 compute units with Soda's four signatures.

| Error | Meaning |
|---|---|
| 9000 | malformed instruction data |
| 9001 | invalid signer set |
| 9002 | wrong account |
| 9003 | the payer did not sign |
| 9004 | invalid signature |
| 9005 | a signature by someone outside the committee |
| 9006 | not enough signatures |
| 9007 | the committee already signed a different answer for these handles |

## Get a result from Soda

[`client/soda.mjs`](client/soda.mjs) runs in a browser or Node: it onboards a wallet, encrypts inputs and fetches signed
results, checking every answer against the signers in Soda's contract. [`client/solana.mjs`](client/solana.mjs) builds the
two instructions and reads results. Soda does not run on Solana, so the encrypted computation happens in your own contract
on Arbitrum One. A web page also needs a relay, because Soda's service does not accept calls from other sites.

Two private comparisons, signed by Soda's evaluators and recorded on Solana:
[true](https://solscan.io/account/8ej4Da1rFVmtSbdse2qEJoaWSjPRT2kBQb6PjccSVqYE) and
[false](https://solscan.io/account/3FBgmNKzrgkYKwfyvZ8WxdYtxz2yppcJkSCecLSF4KG6).

```sh
npm install
npm run check    # the client against Soda's live service and both mainnets: free, no wallet
```

## Build and test

Needs [elan](https://github.com/leanprover/elan), Rust and the Solana CLI.

```sh
./scripts/test.sh                   # certified build, proofs, all tests: about 1 minute after the first build
python3 scripts/mutation-test.py    # break the program 48 ways; the tests must notice each: about 1 minute
```
