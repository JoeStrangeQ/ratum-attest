// Check the client library against Soda's live service and both mainnets. Free: a throwaway wallet, nothing is sent.
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { ethers } from "ethers";
import { Connection, PublicKey } from "@solana/web3.js";
import * as S from "./soda.mjs";
import * as Sol from "./solana.mjs";
const sdk = createRequire(import.meta.url)("soda-bubble-sdk");
const soda = await S.committee(new ethers.JsonRpcProvider(S.MAINNET.rpc, S.MAINNET.chainId, { staticNetwork: true }));

const user = ethers.Wallet.createRandom(), key = await S.onboard(user, soda);
for (const x of [0n, 1n, 1500n, (1n << 64n) - 1n]) {
  const c = ethers.getBytes(ethers.toBeHex((await S.encrypt(x, key, user.address)).ciphertext, 32));
  const back = sdk.decrypt(Buffer.from(key), Buffer.from(c.slice(16)), Buffer.from(c.slice(0, 16)));
  assert.equal(typeof back === "bigint" ? back : BigInt(`0x${Buffer.from(back).toString("hex") || 0}`), x);
}
console.log("✓ onboarding signed by Soda's on-chain committee; Soda's SDK opens our encryption");

const solana = new Connection(process.env.SOLANA_RPC ?? "https://api.mainnet-beta.solana.com"), committee = Sol.committeeAddress(soda);
assert.ok(await solana.getAccountInfo(committee), "Soda's current committee is not registered");
for (const [address, answer] of [["8ej4Da1rFVmtSbdse2qEJoaWSjPRT2kBQb6PjccSVqYE", 1n], ["3FBgmNKzrgkYKwfyvZ8WxdYtxz2yppcJkSCecLSF4KG6", 0n]]) {
  const result = Sol.readResult(await solana.getAccountInfo(new PublicKey(address)), committee);
  assert.equal(BigInt(result.outputs[0]), answer);
  assert.equal(Sol.resultAddress(committee, result.handles).toBase58(), address);
}
console.log("✓ Soda's current committee is registered on Solana; both recorded results read back");
