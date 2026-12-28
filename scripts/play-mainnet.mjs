// One real round on Arbitrum One and Solana mainnet, with real money. Resumable: finished steps are not repeated.
//
//   node scripts/play-mainnet.mjs <evm wallets.json {alice, bob}> <solana keypair.json> --spend-real-money
//
// Deploys PrivateMatch if deploy/mainnet.json has no address. RatumAttest must already be deployed.
import assert from "node:assert/strict";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { ethers } from "ethers";
import { Connection, Keypair, Transaction, sendAndConfirmTransaction } from "@solana/web3.js";
import * as S from "../client/soda.mjs";
import * as M from "../client/match.mjs";
import * as Sol from "../client/solana.mjs";
const [walletsFile, payerFile, flag] = process.argv.slice(2);
if (flag !== "--spend-real-money") throw new Error("this spends real ETH and SOL; add --spend-real-money");
const read = (f) => JSON.parse(readFileSync(f)), write = (f, v) => writeFileSync(f, JSON.stringify(v, null, 2) + "\n", { mode: 0o600 });
const config = "deploy/mainnet.json", progress = "deploy/round-keypair.json"; // gitignored: holds the invitation key
const deployed = read(config), state = existsSync(progress) ? read(progress) : {};
const evm = new ethers.JsonRpcProvider(S.MAINNET.rpc, S.MAINNET.chainId, { staticNetwork: true });
const [alice, bob] = ["alice", "bob"].map((k) => new ethers.Wallet(read(walletsFile)[k], evm));
const solana = new Connection(process.env.SOLANA_RPC ?? "https://api.mainnet-beta.solana.com", "confirmed");
const payer = Keypair.fromSecretKey(Uint8Array.from(read(payerFile)));
const [ethBefore, solBefore] = [await evm.getBalance(alice.address) + await evm.getBalance(bob.address), await solana.getBalance(payer.publicKey)];
assert.equal(await solana.getGenesisHash(), "5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d");
assert.ok((await solana.getAccountInfo(Sol.PROGRAM))?.executable, "deploy the Solana program first");
const fee = { maxFeePerGas: (await evm.getFeeData()).gasPrice * 2n, maxPriorityFeePerGas: 0n };
const sent = async (label, tx) => { const r = await (await tx).wait(); console.log(`✓ ${label}: ${S.MAINNET.explorer}/tx/${r.hash}`); return r; };
const onSolana = async (label, ix) => console.log(`✓ ${label}: https://solscan.io/tx/${await sendAndConfirmTransaction(solana, new Transaction().add(ix), [payer])}`);

const soda = await S.committee(evm);
if (!deployed.privateMatch) {
  const c = await new ethers.ContractFactory(M.artifact.abi, M.artifact.bytecode, alice).deploy(fee);
  deployed.privateMatch = await c.getAddress(); write(config, deployed);
  await sent("PrivateMatch deployed", c.deploymentTransaction());
}
const match = M.at(deployed.privateMatch, alice);
const [ka, kb] = await Promise.all([S.onboard(alice, soda), S.onboard(bob, soda)]);
if (state.room === undefined) {
  state.key ??= ethers.Wallet.createRandom().privateKey; write(progress, state);
  const r = await sent("Alice opens a room, budget 1500", match.create(await S.encrypt(1500, ka, alice.address), ethers.computeAddress(state.key), fee));
  state.room = r.logs.map((l) => match.interface.parseLog(l)).find((l) => l?.name === "Created").args.room.toString(); write(progress, state);
}
if ((await match.getRoom(state.room)).bob === ethers.ZeroAddress) {
  const s = M.invite(state.key, S.MAINNET.chainId, deployed.privateMatch, state.room, bob.address);
  await sent("Bob answers, price 1200", match.connect(bob).join(state.room, await S.encrypt(1200, kb, bob.address), s.v, s.r, s.s, fee));
}
if (!(await match.getRoom(state.room)).revealed) await sent("Bob asks for the answer", match.connect(bob).reveal(state.room, fee));
const room = await match.getRoom(state.room);
const result = await S.fetchResult(deployed.privateMatch, room.decryptID, [ethers.toBeHex(room.answer, 32)], soda);
assert.equal(BigInt(result.outputs[0]), 1n);
console.log(`✓ Soda's evaluators signed: yes (${result.signatures.length} signatures)`);

const committee = Sol.committeeAddress(soda), address = Sol.resultAddress(committee, result.handles);
if (!await solana.getAccountInfo(committee)) await onSolana("Soda's committee registered", Sol.register(payer.publicKey, soda));
if (!await solana.getAccountInfo(address)) await onSolana("answer recorded", Sol.attest(payer.publicKey, committee, result));
const recorded = Sol.readResult(await solana.getAccountInfo(address), committee);
assert.deepEqual([recorded.handles, recorded.outputs], [result.handles, result.outputs]);
console.log(`✓ any Solana program can read it: https://solscan.io/account/${address}\n  committee ${committee}`);
console.log(`  spent ${ethers.formatEther(ethBefore - await evm.getBalance(alice.address) - await evm.getBalance(bob.address))} ETH and ${(solBefore - await solana.getBalance(payer.publicKey)) / 1e9} SOL`);
