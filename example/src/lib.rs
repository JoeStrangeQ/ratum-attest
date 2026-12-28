//! Example consumer: a deal that closes only if a buyer's private budget covers a seller's private price.
//! Not deployed and not audited; it shows the checks a program needs.
//!
//! 1. `Open`: pin the committee and the handle of the answer, before anyone knows the answer.
//! 2. `Settle`: anyone passes the verified result. The deal becomes agreed or declined, once.
#![cfg_attr(target_os = "solana", no_std)]

pub const OPEN: u8 = 0;
pub const SETTLE: u8 = 1;

/// Deal account: `state | committee | handle`.
pub const DEAL_LEN: usize = 65;
pub const WAITING: u8 = 1;
pub const AGREED: u8 = 2;
pub const DECLINED: u8 = 3;

pub const ERR_BAD_INPUT: u32 = 1;
pub const ERR_NOT_OPEN: u32 = 2;
pub const ERR_NOT_THE_RESULT: u32 = 3;

#[cfg(any(target_os = "solana", target_arch = "bpf"))]
mod program {
    use super::*;
    use pinocchio::{
        cpi::{Seed, Signer},
        error::ProgramError,
        AccountView, Address, ProgramResult,
    };
    use pinocchio_system::instructions::CreateAccount;
    use pinocchio::sysvars::{rent::Rent, Sysvar};
    use ratum_attest_reader as attest;

    pinocchio::program_entrypoint!(process, 8);
    pinocchio::no_allocator!();
    pinocchio::nostd_panic_handler!();

    fn process(program_id: &Address, accounts: &mut [AccountView], data: &[u8]) -> ProgramResult {
        match data.split_first() {
            Some((&OPEN, pinned)) if pinned.len() == 64 => open(program_id, accounts, pinned),
            Some((&SETTLE, [])) => settle(program_id, accounts),
            _ => Err(ProgramError::Custom(ERR_BAD_INPUT)),
        }
    }

    /// Data: `committee | handle`. Accounts: payer, deal, System.
    fn open(program_id: &Address, accounts: &mut [AccountView], pinned: &[u8]) -> ProgramResult {
        let [payer, deal, _system] = accounts else {
            return Err(ProgramError::NotEnoughAccountKeys);
        };
        let (committee, handle) = pinned.split_at(32);
        let (address, bump) = Address::find_program_address(&[b"deal", committee, handle], program_id);
        if *deal.address() != address {
            return Err(ProgramError::Custom(ERR_BAD_INPUT));
        }
        let bump = [bump];
        let seeds = [Seed::from(b"deal"), Seed::from(committee), Seed::from(handle), Seed::from(&bump)];
        let lamports = Rent::get()?.try_minimum_balance(DEAL_LEN)?;
        CreateAccount { from: payer, to: deal, lamports, space: DEAL_LEN as u64, owner: program_id }
            .invoke_signed(&[Signer::from(&seeds)])?;
        let mut d = deal.try_borrow_mut()?;
        d[0] = WAITING;
        d[1..].copy_from_slice(pinned);
        Ok(())
    }

    /// Accounts: deal, result.
    fn settle(program_id: &Address, accounts: &mut [AccountView]) -> ProgramResult {
        let [deal, result] = accounts else {
            return Err(ProgramError::NotEnoughAccountKeys);
        };
        if !deal.owned_by(program_id) {
            return Err(ProgramError::Custom(ERR_NOT_OPEN));
        }
        let mut d = deal.try_borrow_mut()?;
        if d[0] != WAITING {
            return Err(ProgramError::Custom(ERR_NOT_OPEN));
        }
        let ours = result.owned_by(&Address::new_from_array(attest::PROGRAM_ID));
        let data = result.try_borrow()?;
        let (committee, handle) = (d[1..33].try_into().unwrap(), d[33..65].try_into().unwrap());
        let answer = ours
            .then(|| attest::output(&attest::PROGRAM_ID, &data, &committee, &handle))
            .flatten()
            .and_then(attest::as_u64)
            .ok_or(ProgramError::Custom(ERR_NOT_THE_RESULT))?;
        d[0] = if answer == 1 { AGREED } else { DECLINED };
        Ok(())
    }
}
