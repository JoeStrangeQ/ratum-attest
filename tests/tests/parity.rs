//! Differential tests: Soda's verifier, exactly as deployed on Arbitrum One, against the compiled Lean program on
//! identical inputs. `PARITY_CASES` and `PARITY_SEED` control the random part; a failure prints how to replay it.
use ratum_attest_tests::{soda::Soda, *};
use std::collections::BTreeMap;

#[test]
fn same_signer_sets() {
    let (mut soda, w) = (Soda::new(), World::new());
    let mut accepted = 0;
    for count in 0..=10u8 {
        for n in 0..=6u8 {
            for t in 0..=6u8 {
                let c = Committee::local(count, n, t);
                let theirs = soda.set_signers(&c.signers, n, t);
                assert_eq!(w.verdict(&[register_ix(w.id(), &c)]) == 0, theirs, "count {count}, n {n}, t {t}");
                accepted += theirs as usize;
            }
        }
    }
    println!("539 shapes, {accepted} accepted by both");
    assert!(accepted > 10);
}

/// Every subset of signers, for every kind of committee.
#[test]
fn same_quorums() {
    let mut soda = Soda::new();
    let mut total = 0;
    for (count, n, t) in [(2, 1, 1), (3, 1, 1), (4, 2, 2), (6, 2, 2), (6, 3, 2), (6, 3, 3), (8, 4, 3), (9, 3, 2), (10, 5, 3)] {
        let c = Committee { domain: soda.domain(), ..Committee::local(count, n, t) };
        assert!(soda.set_signers(&c.signers, n, t));
        let w = World::with(&c);
        let (h, o) = ([[7; 32], [8; 32]], [uint(5), uint(6)]);
        let all = c.sign_by(&(0..count).collect::<Vec<_>>(), &h, &o);
        for mask in 0u32..1 << count {
            let sigs: Vec<_> = (0..count as usize).filter(|i| mask >> i & 1 == 1).map(|i| all[i].clone()).collect();
            let ours = w.verdict(&[attest_ix(w.id(), c.address(), &h, &o, &sigs)]) == 0;
            assert_eq!(ours, soda.accepts(&h, &o, &sigs), "{count}/{n}/{t} {mask:b}");
            total += 1;
        }
    }
    println!("{total} signer subsets, same verdict on all");
}

#[test]
fn same_verdict_on_random_results() {
    let cases: usize = std::env::var("PARITY_CASES").map_or(20_000, |s| s.parse().unwrap());
    let seed: u64 = std::env::var("PARITY_SEED").map_or(1, |s| s.parse().unwrap());
    const WORKERS: usize = 4;
    let mut all: BTreeMap<_, [usize; 2]> = BTreeMap::new();
    std::thread::scope(|s| {
        let runs: Vec<_> = (0..WORKERS).map(|i| s.spawn(move || fuzz(seed * 1000 + i as u64, cases / WORKERS))).collect();
        for run in runs {
            for (k, v) in run.join().unwrap() {
                let e = all.entry(k).or_default();
                e[0] += v[0];
                e[1] += v[1];
            }
        }
    });
    println!("{:16} {:>9} {:>9}", "result", "accepted", "refused");
    all.iter().for_each(|(k, v)| println!("{k:16} {:>9} {:>9}", v[0], v[1]));
    let sum = |i: usize| all.values().map(|v| v[i]).sum::<usize>();
    println!("{:16} {:>9} {:>9}", "total", sum(0), sum(1));
    assert!(sum(0) * 10 > cases && sum(1) * 10 > cases, "one side of the comparison is nearly empty");
}

fn fuzz(seed: u64, cases: usize) -> BTreeMap<&'static str, [usize; 2]> {
    let mut r = Rng(seed);
    let mut soda = Soda::new();
    let mut table: BTreeMap<&str, [usize; 2]> = BTreeMap::new();
    for case in 0..cases / 50 {
        let n = 1 + r.below(5);
        let count = (n * (2 + r.below(10 / n - 1))) as u8;
        let c = Committee { domain: soda.domain(), ..Committee::local(count, n as u8, (n / 2 + 1 + r.below(n - n / 2)) as u8) };
        assert!(soda.set_signers(&c.signers, c.n, c.t));
        let w = World::with(&c);
        for _ in 0..50 {
            // As many handles as fit in a Solana transaction beside the signatures.
            let k = 1 + r.below(if count <= 4 { 8 } else { 4 });
            let mut handles: Vec<Word> = (0..k).map(|_| r.bytes()).collect();
            let mut outputs: Vec<Word> = (0..k).map(|_| r.bytes()).collect();
            let mut by: Vec<u8> = (0..count).filter(|_| r.chance(80)).collect();
            (1..by.len()).rev().for_each(|i| by.swap(i, r.below(i + 1)));
            if by.is_empty() { by.push(0); }
            let i = r.below(by.len());
            let mut signer = c.clone();
            let kinds = ["honest", "honest", "honest", "repeated", "unknown signer", "v 27/28", "bad v", "wrong v",
                "high s", "zero r", "zero s", "s too large", "flipped bit", "other output", "other handle",
                "other domain", "outputs swapped", "no signatures"];
            let kind = kinds[r.below(kinds.len())];
            match kind {
                "repeated" => by.push(by[i]),
                "unknown signer" => by.insert(r.below(by.len() + 1), 50 + r.below(9) as u8),
                "other domain" => signer.domain[r.below(32)] ^= 1 << r.below(8),
                _ => {}
            }
            let mut sigs = signer.sign_by(&by, &handles, &outputs);
            match kind {
                "v 27/28" => sigs.iter_mut().for_each(|s| s[64] += 27),
                "bad v" => sigs[i][64] = [2, 3, 4, 26, 29, 30, 255][r.below(7)],
                "wrong v" => sigs[i][64] ^= 1,
                "high s" => { // the other valid form of the same signature
                    let s = -*k256::ecdsa::Signature::from_slice(&sigs[i][..64]).unwrap().s();
                    sigs[i][32..64].copy_from_slice(&s.to_bytes());
                    sigs[i][64] ^= 1;
                }
                "zero r" => sigs[i][..32].fill(0),
                "zero s" => sigs[i][32..64].fill(0),
                "s too large" => sigs[i][32..64].fill(0xff),
                "flipped bit" => sigs[i][r.below(64)] ^= 1 << r.below(8),
                "other output" => outputs[r.below(k)][r.below(32)] ^= 1 << r.below(8),
                "other handle" => handles[r.below(k)][r.below(32)] ^= 1 << r.below(8),
                "outputs swapped" => outputs.rotate_left(1),
                "no signatures" => sigs.clear(),
                _ => {}
            }
            let theirs = soda.accepts(&handles, &outputs, &sigs);
            let ours = w.verdict(&[attest_ix(w.id(), c.address(), &handles, &outputs, &sigs)]);
            assert_eq!(ours == 0, theirs, "seed {seed} case {case} {kind}: ours {ours}, theirs {theirs}");
            table.entry(kind).or_default()[(!theirs) as usize] += 1;
        }
    }
    table
}
