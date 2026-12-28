//! Soda Labs' decryption verifier, exactly as deployed on Arbitrum One, running in a local EVM.
//! The signer sets are ours, but they are installed through the contract's own `setSigners`.
use crate::{fixture, hex, keccak};
use revm::{
    context::{result::ExecutionResult, TxEnv},
    database::{CacheDB, EmptyDB},
    primitives::{Address, Bytes, TxKind, B256, U256},
    state::{AccountInfo, Bytecode},
    Context, ExecuteCommitEvm, MainBuilder, MainContext,
};

const IMPLEMENTATION_SLOT: &str = "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc";
const OWNER_SLOT: &str = "0x9016d09d72d40fdae2fd8ceac6b6234c7706214fd39c1cd1e609a0528c199300";

pub struct Soda {
    db: CacheDB<EmptyDB>,
    proxy: Address,
    owner: Address,
    chain_id: u64,
}

fn word(n: usize) -> Vec<u8> {
    U256::from(n).to_be_bytes::<32>().to_vec()
}
fn bytes_array(items: &[Vec<u8>]) -> Vec<u8> {
    let (mut heads, mut tails) = (vec![], vec![]);
    for item in items {
        heads.extend(word(32 * items.len() + tails.len()));
        tails.extend(word(item.len()));
        tails.extend(item);
        tails.resize(tails.len().next_multiple_of(32), 0);
    }
    [word(items.len()), heads, tails].concat()
}
fn selector(signature: &str) -> Vec<u8> {
    keccak(signature.as_bytes())[..4].to_vec()
}
/// Calldata for `verifyDecryptionSignatures(handles, outputs, signatures)`.
pub fn verify_calldata(handles: &[[u8; 32]], outputs: &[[u8; 32]], signatures: &[Vec<u8>]) -> Vec<u8> {
    let handles = [word(handles.len()), handles.concat()].concat();
    let outputs = bytes_array(&outputs.iter().map(|o| o.to_vec()).collect::<Vec<_>>());
    let offsets = [word(96), word(96 + handles.len()), word(96 + handles.len() + outputs.len())].concat();
    [selector("verifyDecryptionSignatures(uint256[],bytes[],bytes[])"), offsets, handles, outputs,
        bytes_array(signatures)].concat()
}

impl Default for Soda {
    fn default() -> Self {
        Self::new()
    }
}

impl Soda {
    pub fn new() -> Self {
        let f = fixture("soda-verifier-arbitrum.json");
        let address = |k: &str| Address::from_slice(&hex(&f[k]));
        let (proxy, implementation, owner) = (address("proxy"), address("implementation"), address("owner"));
        let mut db = CacheDB::new(EmptyDB::default());
        for (at, code) in [(proxy, "proxyCode"), (implementation, "implementationCode")] {
            let code = Bytecode::new_raw(hex(&f[code]).into());
            db.insert_account_info(at, AccountInfo { code_hash: code.hash_slow(), code: Some(code), ..Default::default() });
        }
        let slot = |s: &str| U256::from_str_radix(&s[2..], 16).unwrap();
        for (at, value) in [(IMPLEMENTATION_SLOT, implementation), (OWNER_SLOT, owner)] {
            db.insert_account_storage(proxy, slot(at), U256::from_be_bytes(B256::left_padding_from(value.as_slice()).0)).unwrap();
        }
        Self { db, proxy, owner, chain_id: f["chainId"].as_u64().unwrap() }
    }

    /// `Some(output)` on success, `None` when the contract reverts.
    pub fn call(&mut self, data: Vec<u8>) -> Option<Bytes> {
        let mut evm = Context::mainnet().with_db(&mut self.db)
            .modify_cfg_chained(|c| { c.chain_id = self.chain_id; c.disable_nonce_check = true; })
            .build_mainnet();
        let tx = TxEnv::builder().caller(self.owner).kind(TxKind::Call(self.proxy)).data(data.into())
            .gas_limit(10_000_000).gas_price(0).chain_id(Some(self.chain_id)).build().unwrap();
        match evm.transact_commit(tx).expect("EVM") {
            ExecutionResult::Success { output, .. } => Some(output.into_data()),
            _ => None,
        }
    }

    pub fn domain(&mut self) -> [u8; 32] {
        self.call(selector("domainSeparator()")).unwrap()[..].try_into().unwrap()
    }

    /// The contract's own admin call. False when it rejects the set.
    pub fn set_signers(&mut self, signers: &[[u8; 20]], n: u8, t: u8) -> bool {
        let mut data = [selector("setSigners(address[],uint256,uint256)"), word(96), word(n as usize), word(t as usize),
            word(signers.len())].concat();
        for s in signers {
            data.extend([0; 12]);
            data.extend(s);
        }
        self.call(data).is_some()
    }

    pub fn n_and_t(&mut self) -> (u8, u8) {
        let get = |s: &mut Self, f| s.call(selector(f)).unwrap()[31];
        (get(self, "getN()"), get(self, "getT()"))
    }

    /// Would a Solidity consumer accept this result?
    pub fn accepts(&mut self, handles: &[[u8; 32]], outputs: &[[u8; 32]], signatures: &[Vec<u8>]) -> bool {
        self.call(verify_calldata(handles, outputs, signatures)).is_some_and(|out| out.len() == 32 && out[31] == 1)
    }
}
