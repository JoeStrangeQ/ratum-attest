//! Random calls with random corruption, checked against a model. After every transaction, the accounts this program
//! owns must be exactly those the model expects. `FUZZ_STEPS` and `FUZZ_SEED` control it.
use ratum_attest_tests::*;
use solana_pubkey::Pubkey;
use std::collections::HashMap;

#[test]
fn state_matches_the_model() {
    let env = |k: &str, d: u64| std::env::var(k).map_or(d, |s| s.parse().unwrap());
    let (steps, seed) = (env("FUZZ_STEPS", 20_000), env("FUZZ_SEED", 1));
    let counts: Vec<_> = std::thread::scope(|s| {
        let runs: Vec<_> = (0..4).map(|i| s.spawn(move || run(seed * 100 + i, steps / 4))).collect();
        runs.into_iter().map(|r| r.join().unwrap()).collect()
    });
    let (ok, repeat, bad) = counts.iter().fold((0, 0, 0), |a, c| (a.0 + c.0, a.1 + c.1, a.2 + c.2));
    println!("{steps} transactions: {ok} wrote an account, {repeat} succeeded without a change, {bad} refused");
    assert!(ok * 50 > steps && repeat * 100 > steps && bad * 4 > steps);
}

fn run(seed: u64, steps: u64) -> (u64, u64, u64) {
    let mut r = Rng(seed);
    let mut w = World::new();
    let (mut wrote, mut repeat, mut refused) = (0, 0, 0);
    let mut model: HashMap<Pubkey, Vec<u8>> = HashMap::new();
    let shapes = [(2, 1, 1), (4, 2, 2), (6, 3, 2), (8, 4, 3)];
    let mut pool = vec![SYSTEM, ATTEST, EXAMPLE, w.id()];
    for step in 0..steps {
        let (count, n, t) = shapes[r.below(4)];
        let mut c = Committee::local(count, n, t);
        c.domain = uint(1 + r.below(6) as u64 + step / 500 * 6);
        let k = 1 + r.below(3);
        let handles: Vec<Word> = (0..k).map(|_| uint(r.below(4) as u64)).collect();
        let outputs: Vec<Word> = (0..k).map(|_| uint(r.chance(20) as u64)).collect();
        let register = r.chance(25);
        let mut ix = if register {
            register_ix(w.id(), &c)
        } else {
            let by: Vec<u8> = (0..count).filter(|_| r.chance(93)).collect();
            attest_ix(w.id(), c.address(), &handles, &outputs, &c.sign_by(&by, &handles, &outputs))
        };
        if r.chance(30) {
            match r.below(6) {
                0 => { let i = r.below(ix.data.len()); ix.data[i] ^= 1 << r.below(8); }
                1 => { let l = r.below(ix.data.len()); ix.data.truncate(l); }
                2 => ix.data.push(r.next() as u8),
                3 => { let i = r.below(ix.accounts.len()); ix.accounts[i].pubkey = pool[r.below(pool.len())]; ix.accounts[i].is_signer = ix.accounts[i].pubkey == w.id(); }
                4 => { ix.accounts.pop(); }
                _ => { let i = 1 + r.below(ix.accounts.len() - 1); ix.accounts[i].is_writable ^= true; }
            }
        }
        pool.push(ix.accounts[r.below(ix.accounts.len())].pubkey);
        let target = ix.accounts[1].pubkey;
        if !w.send(&[ix.clone()]).is_ok() {
            refused += 1;
        } else {
            // What the submitted bytes say the account must hold. Nothing else is a valid outcome.
            let d = &ix.data;
            if d[0] == 0 {
                let id = keccak(&d[1..]);
                let (key, bump) = Pubkey::find_program_address(&[b"signers", &id], &ATTEST);
                assert_eq!(key, target, "seed {seed} step {step}");
                let mut want = [&b"RATCOMM1"[..], &id, &d[1..35], &[((d.len() - 35) / 20) as u8, bump], &d[35..]].concat();
                want.resize(276, 0);
                match model.insert(key, want.clone()) { None => wrote += 1, Some(old) => { assert_eq!(old, want); repeat += 1 } }
            } else {
                let committee = ix.accounts[2].pubkey;
                let k = d[1] as usize;
                let c = model.get(&committee).unwrap_or_else(|| panic!("seed {seed} step {step}: unregistered committee"));
                // Re-check the signatures without the program's code.
                let word = |i: usize| -> Word { d[2 + 32 * i..][..32].try_into().unwrap() };
                let (h, o): (Vec<_>, Vec<_>) = ((0..k).map(word).collect(), (k..2 * k).map(word).collect());
                let digest = digest(&c[40..72].try_into().unwrap(), &h, &o);
                let (n, t, count) = (c[72] as usize, c[73] as usize, c[74] as usize);
                let signed: Vec<usize> = d[2 + 64 * k..].chunks(65).map(|s| {
                    let v = k256::ecdsa::RecoveryId::from_byte(s[64] % 27).unwrap();
                    let key = k256::ecdsa::VerifyingKey::recover_from_prehash(&digest, &k256::ecdsa::Signature::from_slice(&s[..64]).unwrap(), v).unwrap();
                    let a = &keccak(&key.to_encoded_point(false).as_bytes()[1..])[12..];
                    (0..count).find(|i| &c[76 + 20 * i..][..20] == a).expect("a stranger's signature was accepted")
                }).collect();
                let (operators, soda) = approvals(&signed, n, count);
                assert!(operators >= t && soda > 0, "seed {seed} step {step}: accepted without a quorum");
                assert_eq!(target, result_address(&committee, &h));
                match model.get(&target) {
                    Some(old) => { assert_eq!(old[56..], d[2..2 + 64 * k]); repeat += 1 }
                    None => {
                        let slot = w.svm.get_sysvar::<solana_clock::Clock>().slot;
                        let want = [&b"RATRSLT1"[..], committee.as_ref(), &slot.to_le_bytes(), &(k as u64).to_le_bytes(), &d[2..2 + 64 * k]].concat();
                        model.insert(target, want);
                        wrote += 1;
                    }
                }
            }
        }
        for key in ix.accounts.iter().map(|a| a.pubkey) {
            let ours = w.account(&key).filter(|a| a.owner == ATTEST).map(|a| a.data);
            assert_eq!(ours.as_ref(), model.get(&key), "seed {seed} step {step}");
        }
    }
    for (key, want) in &model {
        assert_eq!(&w.account(key).unwrap().data, want);
    }
    (wrote, repeat, refused)
}

/// How many evaluators have every operator signature, and how many of those also have their Soda signature.
fn approvals(signed: &[usize], n: usize, count: usize) -> (usize, usize) {
    let full: Vec<usize> = (0..n).filter(|e| (*e..count - n).step_by(n).all(|p| signed.contains(&p))).collect();
    (full.len(), full.iter().filter(|e| signed.contains(&(count - n + *e))).count())
}
