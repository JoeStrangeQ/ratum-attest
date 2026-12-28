// Real rounds (yes, no, equal amounts) on Arbitrum One and Solana mainnet, with real money. Resumable: finished steps are not repeated.
//
//   node scripts/play-mainnet.mjs <evm wallets.json {alice, bob}> <solana keypair.json> --spend-real-money
//
// Deploys PrivateMatch if deploy/mainnet.json has no address. RatumAttest must already be deployed.
import assert from "node:assert/strict";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { ethers } from "ethers";
import { Connection, Keypair, Transaction } from "@solana/web3.js";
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
const onSolana = async (label, ix) => {
  const life = await solana.getLatestBlockhash(), tx = new Transaction({ feePayer: payer.publicKey, ...life }).add(ix);
  tx.sign(payer);
  const signature = await solana.sendRawTransaction(tx.serialize(), { maxRetries: 20 });
  console.log(`✓ ${label}: https://solscan.io/tx/${await Sol.confirmed(solana, signature, life.lastValidBlockHeight)}`);
};

const soda = await S.committee(evm);
if (!deployed.privateMatch) {
  const c = await new ethers.ContractFactory(M.artifact.abi, M.artifact.bytecode, alice).deploy(fee);
  deployed.privateMatch = await c.getAddress(); write(config, deployed);
  await sent("PrivateMatch deployed", c.deploymentTransaction());
}
const match = M.at(deployed.privateMatch, alice);
const [ka, kb] = await Promise.all([S.onboard(alice, soda), S.onboard(bob, soda)]);
const committee = Sol.committeeAddress(soda);
// Every outcome is checked before anything goes to Solana: a swapped or constant answer cannot pass.
const rounds = [{ budget: 1500, price: 1200, want: 1n, record: true }, { budget: 1500, price: 1800, want: 0n, record: true }, { budget: 1500, price: 1500, want: 1n }];
state.rounds ??= {};
for (const [i, { budget, price, want }] of rounds.entries()) {
  const now = (state.rounds[i] ??= { key: ethers.Wallet.createRandom().privateKey }); write(progress, state);
  if (now.room === undefined) {
    const r = await sent(`Alice opens a room, budget ${budget}`, match.create(await S.encrypt(budget, ka, alice.address), ethers.computeAddress(now.key), fee));
    now.room = r.logs.map((l) => match.interface.parseLog(l)).find((l) => l?.name === "Created").args.room.toString(); write(progress, state);
  }
  if ((await match.getRoom(now.room)).bob === ethers.ZeroAddress) {
    const s = M.invite(now.key, S.MAINNET.chainId, deployed.privateMatch, now.room, bob.address);
    await sent(`Bob answers, price ${price}`, match.connect(bob).join(now.room, await S.encrypt(price, kb, bob.address), s.v, s.r, s.s, fee));
  }
  if (!(await match.getRoom(now.room)).revealed) await sent("Bob asks for the answer", match.connect(bob).reveal(now.room, fee));
  const room = await match.getRoom(now.room);
  rounds[i].result = await S.fetchResult(deployed.privateMatch, room.decryptID, [ethers.toBeHex(room.answer, 32)], soda);
  assert.equal(BigInt(rounds[i].result.outputs[0]), want, `budget ${budget}, price ${price}`);
  console.log(`✓ Soda's evaluators signed: ${want ? "yes" : "no"} (${rounds[i].result.signatures.length} signatures)`);
}
if (!await solana.getAccountInfo(committee)) await onSolana("Soda's committee registered", Sol.register(payer.publicKey, soda));
for (const { result, record } of rounds) {
  if (!record) continue;
  const address = Sol.resultAddress(committee, result.handles);
  if (!await solana.getAccountInfo(address)) await onSolana("answer recorded", Sol.attest(payer.publicKey, committee, result));
  const recorded = Sol.readResult(await solana.getAccountInfo(address), committee);
  assert.deepEqual([recorded.handles, recorded.outputs], [result.handles, result.outputs]);
  console.log(`✓ any Solana program can read it: https://solscan.io/account/${address}`);
}
console.log(`  spent ${ethers.formatEther(ethBefore - await evm.getBalance(alice.address) - await evm.getBalance(bob.address))} ETH and ${(solBefore - await solana.getBalance(payer.publicKey)) / 1e9} SOL`);
