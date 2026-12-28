//! LiteSVM harness for the compiled Lean program and the example consumer.
use k256::ecdsa::SigningKey;
use litesvm::{types::TransactionMetadata, LiteSVM};
use serde_json::Value;
use sha3::{Digest, Keccak256};
use solana_account::Account;
use solana_instruction::{AccountMeta, Instruction};
use solana_instruction_error::InstructionError;
use solana_keypair::Keypair;
use solana_pubkey::Pubkey;
use solana_signer::Signer;
use solana_transaction::Transaction;
use solana_transaction_error::TransactionError;

pub mod soda;

pub const ATTEST: Pubkey = Pubkey::new_from_array(ratum_attest_reader::PROGRAM_ID);
pub const EXAMPLE: Pubkey = Pubkey::new_from_array([9; 32]);
pub const SYSTEM: Pubkey = solana_sdk_ids::system_program::ID;

pub const BAD_DATA: u32 = 9000;
pub const BAD_SIGNER_SET: u32 = 9001;
pub const BAD_ACCOUNT: u32 = 9002;
pub const NOT_SIGNER: u32 = 9003;
pub const BAD_SIGNATURE: u32 = 9004;
pub const UNKNOWN_SIGNER: u32 = 9005;
pub const NO_QUORUM: u32 = 9006;
pub const CONFLICT: u32 = 9007;

pub type Word = [u8; 32];
pub type Outcome = Result<TransactionMetadata, TransactionError>;

pub fn fixture(name: &str) -> Value {
    let path = format!("{}/../fixtures/{name}", env!("CARGO_MANIFEST_DIR"));
    serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
}
pub fn hex(value: &Value) -> Vec<u8> {
    let s = value.as_str().unwrap().trim_start_matches("0x");
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect()
}
pub fn keccak(bytes: &[u8]) -> Word {
    Keccak256::digest(bytes).into()
}
pub fn uint(value: u64) -> Word {
    let mut out = [0; 32];
    out[24..].copy_from_slice(&value.to_be_bytes());
    out
}

/// Independent (off-chain) EIP-712 digest of `DecryptionResult(handles, outputs)`.
pub fn digest(domain: &Word, handles: &[Word], outputs: &[Word]) -> Word {
    let ty = keccak(b"DecryptionResult(uint256[] handles,bytes[] results)");
    let hashed: Vec<Word> = outputs.iter().map(|o| keccak(o)).collect();
    let body = keccak(&[ty, keccak(&handles.concat()), keccak(&hashed.concat())].concat());
    keccak(&[&b"\x19\x01"[..], domain, &body].concat())
}
pub fn eth_key(byte: u8) -> SigningKey {
    SigningKey::from_slice(&[byte; 32]).unwrap()
}
pub fn eth_address(key: &SigningKey) -> [u8; 20] {
    keccak(&key.verifying_key().to_encoded_point(false).as_bytes()[1..])[12..].try_into().unwrap()
}
pub fn sign(key: &SigningKey, digest: &Word) -> Vec<u8> {
    let (signature, v) = key.sign_prehash_recoverable(digest).unwrap();
    [&signature.to_bytes()[..], &[v.to_byte()]].concat()
}

#[derive(Clone, Debug, PartialEq)]
pub struct Committee {
    pub domain: Word,
    pub n: u8,
    pub t: u8,
    pub signers: Vec<[u8; 20]>,
}

impl Committee {
    /// `count` deterministic keys, the scheme Soda's shared vectors use.
    pub fn local(count: u8, n: u8, t: u8) -> Self {
        Self { domain: [0x22; 32], n, t, signers: (1..=count).map(|i| eth_address(&eth_key(i))).collect() }
    }
    /// Soda's live Arbitrum One signer set.
    pub fn arbitrum() -> Self {
        let f = fixture("soda-arbitrum-one.json");
        Self {
            domain: hex(&f["domainSeparator"]).try_into().unwrap(),
            n: f["n"].as_u64().unwrap() as u8,
            t: f["t"].as_u64().unwrap() as u8,
            signers: f["signers"].as_array().unwrap().iter().map(|s| hex(s).try_into().unwrap()).collect(),
        }
    }
    pub fn content(&self) -> Vec<u8> {
        [&self.domain[..], &[self.n, self.t], &self.signers.concat()].concat()
    }
    pub fn address(&self) -> Pubkey {
        Pubkey::find_program_address(&[b"signers", &keccak(&self.content())], &ATTEST).0
    }
    pub fn sign_by(&self, by: &[u8], handles: &[Word], outputs: &[Word]) -> Vec<Vec<u8>> {
        let d = digest(&self.domain, handles, outputs);
        by.iter().map(|p| sign(&eth_key(p + 1), &d)).collect()
    }
}

pub fn result_address(committee: &Pubkey, handles: &[Word]) -> Pubkey {
    Pubkey::find_program_address(&[b"result", committee.as_ref(), &keccak(&handles.concat())], &ATTEST).0
}

pub fn register_ix(payer: Pubkey, c: &Committee) -> Instruction {
    Instruction { program_id: ATTEST, data: [vec![0], c.content()].concat(), accounts: vec![
        AccountMeta::new(payer, true), AccountMeta::new(c.address(), false), AccountMeta::new_readonly(SYSTEM, false)] }
}
pub fn attest_ix(payer: Pubkey, committee: Pubkey, handles: &[Word], outputs: &[Word], sigs: &[Vec<u8>]) -> Instruction {
    let data = [&[1, handles.len() as u8][..], &handles.concat(), &outputs.concat(), &sigs.concat()].concat();
    Instruction { program_id: ATTEST, data, accounts: vec![
        AccountMeta::new(payer, true), AccountMeta::new(result_address(&committee, handles), false),
        AccountMeta::new_readonly(committee, false), AccountMeta::new_readonly(SYSTEM, false)] }
}
pub fn compute_limit() -> Instruction {
    Instruction { program_id: solana_sdk_ids::compute_budget::ID, accounts: vec![],
        data: [&[2][..], &1_400_000u32.to_le_bytes()].concat() }
}

pub struct World {
    pub svm: LiteSVM,
    pub payer: Keypair,
}

impl Default for World {
    fn default() -> Self {
        Self::new()
    }
}

impl World {
    pub fn new() -> Self {
        let mut features = LiteSVM::mainnet_feature_set();
        features.activate(&agave_feature_set::direct_account_pointers_in_program_input::ID, 476_064_000);
        let mut svm = LiteSVM::new().with_feature_set(features);
        let root = format!("{}/..", env!("CARGO_MANIFEST_DIR"));
        let so = std::env::var("ATTEST_SO").unwrap_or(format!("{root}/build/ratum_attest.so"));
        svm.add_program(ATTEST, &std::fs::read(so).expect("run scripts/build.sh first")).unwrap();
        let example = std::fs::read(format!("{root}/target/deploy/ratum_attest_example.so"));
        svm.add_program(EXAMPLE, &example.expect("run scripts/test.sh, which builds the example")).unwrap();
        let payer = Keypair::new();
        svm.airdrop(&payer.pubkey(), 1_000_000_000_000).unwrap();
        svm.warp_to_slot(77);
        Self { svm, payer }
    }
    pub fn with(c: &Committee) -> Self {
        let mut w = Self::new();
        w.register(c).unwrap();
        w
    }
    pub fn id(&self) -> Pubkey {
        self.payer.pubkey()
    }
    pub fn tx(&self, ixs: &[Instruction]) -> Transaction {
        let all = [&[compute_limit()][..], ixs].concat();
        Transaction::new_signed_with_payer(&all, Some(&self.id()), &[&self.payer], self.svm.latest_blockhash())
    }
    pub fn send(&mut self, ixs: &[Instruction]) -> Outcome {
        self.svm.expire_blockhash();
        let tx = self.tx(ixs);
        self.svm.send_transaction(tx).map_err(|e| e.err)
    }
    /// The program error the instructions would end with, 0 for success. Changes nothing.
    pub fn verdict(&self, ixs: &[Instruction]) -> u32 {
        match self.svm.simulate_transaction(self.tx(ixs)) {
            Ok(_) => 0,
            Err(e) => code_of(&e.err),
        }
    }
    pub fn register(&mut self, c: &Committee) -> Outcome {
        self.send(&[register_ix(self.id(), c)])
    }
    pub fn attest(&mut self, c: &Committee, handles: &[Word], outputs: &[Word], sigs: &[Vec<u8>]) -> Outcome {
        self.send(&[attest_ix(self.id(), c.address(), handles, outputs, sigs)])
    }
    pub fn account(&self, key: &Pubkey) -> Option<Account> {
        self.svm.get_account(key).filter(|a| a.lamports > 0)
    }
    pub fn put(&mut self, key: Pubkey, owner: Pubkey, data: Vec<u8>) {
        self.svm.set_account(key, Account { lamports: 1_000_000_000, data, owner, executable: false, rent_epoch: 0 }).unwrap();
    }
}

pub fn code_of(e: &TransactionError) -> u32 {
    match e {
        TransactionError::InstructionError(_, InstructionError::Custom(c)) => *c,
        other => panic!("unexpected {other:?}"),
    }
}
#[track_caller]
pub fn assert_code(outcome: Outcome, code: u32) {
    match outcome {
        Err(e) => assert_eq!(code_of(&e), code),
        Ok(_) => panic!("expected error {code}, but the transaction succeeded"),
    }
}

/// A small deterministic generator, so any failure can be replayed from its seed.
pub struct Rng(pub u64);
impl Rng {
    pub fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }
    pub fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
    pub fn chance(&mut self, percent: usize) -> bool {
        self.below(100) < percent
    }
    pub fn bytes(&mut self) -> Word {
        let mut b = [0; 32];
        b.chunks_mut(8).for_each(|c| c.copy_from_slice(&self.next().to_le_bytes()));
        b
    }
}
