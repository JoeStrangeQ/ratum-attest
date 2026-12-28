//! Use a result that Soda's evaluators signed, from any Solana program.
//!
//! RatumAttest checked the signatures and wrote the result to an account it owns. Your program receives that
//! account and calls [`output`]. No CPI is needed, and any framework works: pass the account's owner and data.
//!
//! Three things remain yours:
//! * **Pin the committee and the handle beforehand**, in your own account. Anyone can have Soda sign *some* value;
//!   only the handle says which one it is.
//! * **Act once.** A result is permanent and can be shown again, so record that you used it.
//! * **Decide what happens if no result ever comes**, for example after a deadline.
#![no_std]

/// The program that owns every result: `Ds4s81AMjtDu249ZPpqYxvoWhjr5Ry2MsW7PXjekJDem`
pub const PROGRAM_ID: [u8; 32] = [191, 31, 167, 28, 135, 23, 56, 215, 228, 66, 6, 14, 152, 250, 19, 178, 41, 114, 146, 114, 251, 188, 55, 24, 28, 68, 128, 144, 132, 168, 76, 54];
pub const RESULT_DISC: [u8; 8] = *b"RATRSLT1";
/// PDA seeds of a result: this, the committee's address, `keccak256` of its handles.
pub const RESULT_SEED: &[u8] = b"result";
/// PDA seeds of a committee: this, `keccak256(domain | n | t | signers)`.
pub const COMMITTEE_SEED: &[u8] = b"signers";
const HEADER: usize = 56;

type Word = [u8; 32];

/// The value `committee` signed for `handle`, as a big-endian `uint256`. `None` unless the account is a result
/// that RatumAttest verified for that committee, and it contains that handle.
pub fn output<'a>(owner: &Word, data: &'a [u8], committee: &Word, handle: &Word) -> Option<&'a Word> {
    if owner != &PROGRAM_ID || data.len() < HEADER || data[..8] != RESULT_DISC || &data[8..40] != committee {
        return None;
    }
    let count = data[48] as usize;
    if data.len() != HEADER + 64 * count {
        return None;
    }
    let word = |i: usize| -> &'a Word { data[HEADER + 32 * i..][..32].try_into().unwrap() };
    (0..count).find(|&i| word(i) == handle).map(|i| word(count + i))
}

/// The slot in which the result was written. Call [`output`] first.
pub fn slot(data: &[u8]) -> u64 {
    u64::from_le_bytes(data[40..48].try_into().unwrap())
}

/// The value as a `u64`, or `None` if it is larger.
pub fn as_u64(output: &Word) -> Option<u64> {
    let (high, low) = output.split_at(24);
    high.iter().all(|b| *b == 0).then(|| u64::from_be_bytes(low.try_into().unwrap()))
}
