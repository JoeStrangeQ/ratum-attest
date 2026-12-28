use ratum_attest_example as example;
use ratum_attest_reader as reader;
use ratum_attest_tests::*;
use solana_instruction::{AccountMeta, Instruction};
use solana_keypair::Keypair;
use solana_pubkey::Pubkey;
use solana_signer::Signer;
use solana_transaction::Transaction;

const H: Word = [0x11; 32];
fn six() -> Committee {
    Committee::local(6, 3, 2)
}
/// A quorum of `six()`: two operators and their two Soda co-signers.
const Q: [u8; 4] = [0, 1, 3, 4];

#[test]
fn soda_mainnet_results_are_recorded() {
    let c = Committee::arbitrum();
    let mut w = World::with(&c);
    for r in fixture("soda-arbitrum-one.json")["results"].as_array().unwrap() {
        let word = |k: &str| -> Word { hex(&r[k]).try_into().unwrap() };
        let (handle, output) = (word("handle"), word("output"));
        let sigs: Vec<_> = r["signatures"].as_array().unwrap().iter().map(hex).collect();
        assert_code(w.attest(&c, &[handle], &[uint(99_999)], &sigs), UNKNOWN_SIGNER);
        let meta = w.attest(&c, &[handle], &[output], &sigs).unwrap();
        println!("attest: {} CU", meta.compute_units_consumed);
        let a = w.account(&result_address(&c.address(), &[handle])).unwrap();
        assert_eq!(reader::output(&a.owner.to_bytes(), &a.data, &c.address().to_bytes(), &handle), Some(&output));
        assert_eq!(reader::slot(&a.data), 77);
    }
}

#[test]
fn a_committee_is_its_content() {
    let c = six();
    let mut w = World::with(&c);
    let a = w.account(&c.address()).unwrap();
    assert_eq!(a.owner, ATTEST);
    let mut want = [&b"RATCOMM1"[..], &keccak(&c.content()), &c.domain, &[3, 2, 6]].concat();
    want.push(Pubkey::find_program_address(&[b"signers", &keccak(&c.content())], &ATTEST).1);
    want.extend(c.signers.concat());
    want.resize(276, 0);
    assert_eq!(a.data, want);
    // Again, by anyone: succeeds and changes nothing.
    let before = w.svm.get_balance(&w.id()).unwrap();
    w.register(&c).unwrap();
    assert_eq!(w.account(&c.address()).unwrap(), a);
    assert_eq!(before - w.svm.get_balance(&w.id()).unwrap(), 5000);
    // Any difference is another address.
    let mut other = c.clone();
    other.domain[0] ^= 1;
    let mut ix = register_ix(w.id(), &other);
    ix.accounts[1].pubkey = c.address();
    assert_code(w.send(&[ix]), BAD_ACCOUNT);
    w.register(&other).unwrap();
}

#[test]
fn bad_committees_are_refused() {
    let w = World::new();
    for i in 0..6 {
        for bad in [[0; 20], six().signers[(i + 1) % 6]] {
            let mut c = six();
            c.signers[i] = bad;
            assert_eq!(w.verdict(&[register_ix(w.id(), &c)]), BAD_SIGNER_SET);
        }
    }
    for len in [1, 34, 36, 54, 56, 154] {
        let mut ix = register_ix(w.id(), &six());
        ix.data.truncate(len);
        assert_eq!(w.verdict(&[ix]), BAD_DATA, "{len}");
    }
}

#[test]
fn one_to_eight_handles_fit_in_a_transaction() {
    let c = six();
    let mut w = World::with(&c);
    for k in 1..=8u8 {
        let handles: Vec<Word> = (0..k).map(|i| [k * 16 + i; 32]).collect();
        let outputs: Vec<Word> = (0..k).map(|i| [k ^ (i + 100); 32]).collect();
        let sigs = c.sign_by(&Q, &handles, &outputs);
        w.attest(&c, &handles, &outputs, &sigs).unwrap();
        let a = w.account(&result_address(&c.address(), &handles)).unwrap();
        let want = [&b"RATRSLT1"[..], c.address().as_ref(), &77u64.to_le_bytes(), &(k as u64).to_le_bytes(),
            &handles.concat(), &outputs.concat()].concat();
        assert_eq!(a.data, want);
        assert_eq!(a.lamports, w.svm.minimum_balance_for_rent_exemption(want.len()));
        for (h, o) in handles.iter().zip(&outputs) {
            assert_eq!(reader::output(&a.owner.to_bytes(), &a.data, &c.address().to_bytes(), h), Some(o));
        }
        if k > 1 {
            let mut swapped = outputs.clone();
            swapped.swap(0, 1);
            assert_eq!(w.verdict(&[attest_ix(w.id(), c.address(), &handles, &swapped, &sigs)]), UNKNOWN_SIGNER);
        }
    }
    let wire = 1 + 64 + w.tx(&[attest_ix(w.id(), c.address(), &[H; 8], &[H; 8], &c.sign_by(&Q, &[H; 8], &[H; 8]))]).message_data().len();
    println!("eight handles, four signatures: {wire} of 1232 bytes");
    assert!(wire <= 1232);
}

#[test]
fn the_first_result_is_permanent() {
    let c = six();
    let mut w = World::with(&c);
    let (yes, no) = ([uint(1)], [uint(0)]);
    w.attest(&c, &[H], &yes, &c.sign_by(&Q, &[H], &yes)).unwrap();
    let key = result_address(&c.address(), &[H]);
    let first = w.account(&key).unwrap();
    w.svm.warp_to_slot(500);
    // The same again, with other signatures: harmless.
    w.attest(&c, &[H], &yes, &c.sign_by(&[1, 2, 4, 5], &[H], &yes)).unwrap();
    // A committee that signs two answers cannot replace the first, nor can bad signatures pass as a repeat.
    assert_code(w.attest(&c, &[H], &no, &c.sign_by(&Q, &[H], &no)), CONFLICT);
    assert_code(w.attest(&c, &[H], &yes, &[]), NO_QUORUM);
    assert_eq!(w.account(&key).unwrap(), first);
}

#[test]
fn quorum_and_signatures() {
    let c = six();
    let w = World::with(&c);
    let out = [uint(1)];
    let verdict = |sigs: &[Vec<u8>]| w.verdict(&[attest_ix(w.id(), c.address(), &[H], &out, sigs)]);
    let by = |p: &[u8]| c.sign_by(p, &[H], &out);
    assert_eq!(verdict(&by(&Q)), 0);
    assert_eq!(verdict(&by(&[0, 1])), NO_QUORUM);
    assert_eq!(verdict(&by(&[0, 0, 3, 3])), NO_QUORUM);
    assert_eq!(verdict(&by(&[0, 1, 3, 4, 8])), UNKNOWN_SIGNER);
    let mut sigs = by(&Q);
    sigs[3][64] = 5;
    assert_eq!(verdict(&sigs), BAD_SIGNATURE);
    sigs[3][..64].fill(0);
    sigs[3][64] = 0;
    assert_eq!(verdict(&sigs), BAD_SIGNATURE);
}

/// A signer whose address differs from a committee member's in one bit only, wherever that bit is.
#[test]
fn addresses_are_compared_in_full() {
    let (c, out) = (six(), [uint(1)]);
    for byte in 0..20 {
        let mut near = c.clone();
        near.signers[0][byte] ^= 1;
        let w = World::with(&near);
        let sigs = c.sign_by(&Q, &[H], &out);
        assert_eq!(w.verdict(&[attest_ix(w.id(), near.address(), &[H], &out, &sigs)]), UNKNOWN_SIGNER, "byte {byte}");
    }
}

/// Recovery ids 2 and 3 recover a key when `r` is tiny, but Ethereum's `ecrecover` refuses them.
#[test]
fn recovery_ids_ethereum_refuses_are_rejected() {
    use k256::ecdsa::{RecoveryId, Signature, VerifyingKey};
    let mut c = Committee::local(2, 1, 1);
    let out = [uint(1)];
    let d = digest(&c.domain, &[H], &out);
    let (signature, key) = (1u8..=255).find_map(|r| {
        let (mut rb, mut sb) = ([0u8; 32], [0u8; 32]);
        (rb[31], sb[31]) = (r, 1);
        let sig = Signature::from_scalars(rb, sb).ok()?;
        Some((sig, VerifyingKey::recover_from_prehash(&d, &sig, RecoveryId::from_byte(2).unwrap()).ok()?))
    }).unwrap();
    c.signers[0] = keccak(&key.to_encoded_point(false).as_bytes()[1..])[12..].try_into().unwrap();
    let w = World::with(&c);
    for v in [2, 29] {
        let sigs = [[&signature.to_bytes()[..], &[v]].concat(), c.sign_by(&[1], &[H], &out).remove(0)];
        assert_eq!(w.verdict(&[attest_ix(w.id(), c.address(), &[H], &out, &sigs)]), BAD_SIGNATURE);
    }
}

#[test]
fn malformed_attest_data() {
    let c = six();
    let w = World::with(&c);
    let good = attest_ix(w.id(), c.address(), &[H], &[H], &c.sign_by(&Q, &[H], &[H]));
    let with = |data: Vec<u8>| w.verdict(&[Instruction { data, ..good.clone() }]);
    for len in [0, 1, 2, 65, 67, 325] {
        assert_eq!(with(good.data[..len].to_vec()), BAD_DATA, "{len}");
    }
    for (at, value) in [(0, 2), (0, 255), (1, 0), (1, 9), (1, 255)] {
        let mut data = good.data.clone();
        data[at] = value;
        assert_eq!(with(data), BAD_DATA, "byte {at} = {value}");
    }
    let nine = attest_ix(w.id(), c.address(), &[H; 9], &[H; 9], &[]);
    assert_eq!(w.verdict(&[nine]), BAD_DATA);
    let none = attest_ix(w.id(), c.address(), &[], &[], &c.sign_by(&Q, &[], &[]));
    assert_eq!(w.verdict(&[none]), BAD_DATA);
}

#[test]
fn substituted_accounts() {
    let c = six();
    let mut w = World::with(&c);
    let sigs = c.sign_by(&Q, &[H], &[H]);
    let good = attest_ix(w.id(), c.address(), &[H], &[H], &sigs);
    // A committee-shaped account of another program, one of the wrong size, one of the wrong type.
    let real = w.account(&c.address()).unwrap().data;
    let mut result_disc = real.clone();
    result_disc[..8].copy_from_slice(b"RATRSLT1");
    let mut longer = real.clone();
    longer.push(0);
    for (owner, data) in [(EXAMPLE, real), (ATTEST, longer), (ATTEST, result_disc)] {
        let fake = Pubkey::new_unique();
        w.put(fake, owner, data);
        assert_eq!(w.verdict(&[attest_ix(w.id(), fake, &[H], &[H], &sigs)]), BAD_ACCOUNT);
    }
    // Another address for the result, another program for System.
    for (i, code) in [(1, BAD_ACCOUNT), (3, BAD_ACCOUNT)] {
        let mut ix = good.clone();
        ix.accounts[i].pubkey = Pubkey::new_unique();
        assert_eq!(w.verdict(&[ix]), code, "account {i}");
    }
    let mut ix = register_ix(w.id(), &Committee::local(4, 2, 2));
    ix.accounts[2].pubkey = Pubkey::new_unique();
    assert_eq!(w.verdict(&[ix]), BAD_ACCOUNT);
    // Rent cannot be charged to somebody who did not sign.
    for mut ix in [good.clone(), register_ix(w.id(), &Committee::local(4, 2, 2))] {
        let victim = Keypair::new().pubkey();
        w.svm.airdrop(&victim, 1_000_000_000).unwrap();
        ix.accounts[0] = AccountMeta::new(victim, false);
        assert_eq!(w.verdict(&[ix]), NOT_SIGNER);
    }
}

/// Lamports sent early to an address, which anyone can do, must not block it or be charged twice.
#[test]
fn prefunded_addresses() {
    for (extra, name) in [(890_880, "part"), (50_000_000, "more than enough")] {
        let c = six();
        let mut w = World::new();
        w.svm.airdrop(&c.address(), extra).unwrap();
        w.register(&c).unwrap();
        let key = result_address(&c.address(), &[H]);
        w.svm.airdrop(&key, extra).unwrap();
        w.attest(&c, &[H], &[H], &c.sign_by(&Q, &[H], &[H])).unwrap();
        for key in [c.address(), key] {
            let a = w.account(&key).unwrap();
            assert_eq!(a.lamports, extra.max(w.svm.minimum_balance_for_rent_exemption(a.data.len())), "{name}");
            assert_eq!(a.owner, ATTEST);
        }
    }
}

// ------------------------------------------------------------------ the example consumer

fn deal(committee: &Pubkey, handle: &Word) -> Pubkey {
    Pubkey::find_program_address(&[b"deal", committee.as_ref(), handle], &EXAMPLE).0
}
fn open_ix(payer: Pubkey, committee: &Pubkey, handle: &Word) -> Instruction {
    Instruction { program_id: EXAMPLE, data: [&[example::OPEN][..], committee.as_ref(), handle].concat(), accounts: vec![
        AccountMeta::new(payer, true), AccountMeta::new(deal(committee, handle), false), AccountMeta::new_readonly(SYSTEM, false)] }
}
fn settle_ix(deal: Pubkey, result: Pubkey) -> Instruction {
    Instruction { program_id: EXAMPLE, data: vec![example::SETTLE],
        accounts: vec![AccountMeta::new(deal, false), AccountMeta::new_readonly(result, false)] }
}

/// Verified and used in one transaction, sent by a stranger, for both answers.
#[test]
fn another_program_acts_on_the_result() {
    for (answer, state) in [(1, example::AGREED), (0, example::DECLINED)] {
        let c = six();
        let mut w = World::with(&c);
        w.send(&[open_ix(w.id(), &c.address(), &H)]).unwrap();
        let (d, r) = (deal(&c.address(), &H), result_address(&c.address(), &[H]));
        let stranger = Keypair::new();
        w.svm.airdrop(&stranger.pubkey(), 1_000_000_000).unwrap();
        let out = [uint(answer)];
        let ixs = [attest_ix(stranger.pubkey(), c.address(), &[H], &out, &c.sign_by(&Q, &[H], &out)), settle_ix(d, r)];
        let tx = Transaction::new_signed_with_payer(&ixs, Some(&stranger.pubkey()), &[&stranger], w.svm.latest_blockhash());
        let meta = w.svm.send_transaction(tx).unwrap();
        println!("attest and settle: {} CU", meta.compute_units_consumed);
        assert_eq!(w.account(&d).unwrap().data[0], state);
        assert_code(w.send(&[settle_ix(d, r)]), example::ERR_NOT_OPEN);
    }
}

/// Every wrong account a consumer could be handed.
#[test]
fn the_reader_refuses_everything_else() {
    let c = six();
    let mut w = World::with(&c);
    w.send(&[open_ix(w.id(), &c.address(), &H)]).unwrap();
    let d = deal(&c.address(), &H);
    let yes = [uint(1)];
    // A genuine result for a handle somebody else chose.
    w.attest(&c, &[[5; 32]], &yes, &c.sign_by(&Q, &[[5; 32]], &yes)).unwrap();
    // A genuine result for the right handle, from a committee somebody else made up.
    let mine = Committee::local(4, 2, 2);
    w.register(&mine).unwrap();
    w.attest(&mine, &[H], &yes, &mine.sign_by(&[0, 1, 2, 3], &[H], &yes)).unwrap();
    // The right bytes, in an account RatumAttest does not own.
    w.attest(&c, &[H], &yes, &c.sign_by(&Q, &[H], &yes)).unwrap();
    let real = result_address(&c.address(), &[H]);
    let copy = Pubkey::new_unique();
    w.put(copy, EXAMPLE, w.account(&real).unwrap().data);
    let wrong = [result_address(&c.address(), &[[5; 32]]), result_address(&mine.address(), &[H]), copy, c.address(), Pubkey::new_unique()];
    for r in wrong {
        assert_eq!(w.verdict(&[settle_ix(d, r)]), example::ERR_NOT_THE_RESULT);
    }
    w.send(&[settle_ix(d, real)]).unwrap();
}
