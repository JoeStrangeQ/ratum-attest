// Rehearse Alice and Bob on Soda's live mainnet contracts. Free: throwaway wallets, simulated transactions.
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { ethers } from "ethers";
import * as S from "./soda.mjs";
import * as M from "./match.mjs";
const sdk = createRequire(import.meta.url)("soda-bubble-sdk");
const p = new ethers.JsonRpcProvider(S.MAINNET.rpc, S.MAINNET.chainId, { staticNetwork: true });
const soda = await S.committee(p);
const [alice, bob, eve, link] = Array.from({ length: 4 }, () => ethers.Wallet.createRandom());
const [ka, kb, ke] = await Promise.all([alice, bob, eve].map((w) => S.onboard(w, soda)));

// Our encryption opens with Soda's SDK.
for (const x of [0n, 1n, 1500n, (1n << 64n) - 1n]) {
  const c = ethers.getBytes(ethers.toBeHex((await S.encrypt(x, ka, alice.address)).ciphertext, 32));
  const back = sdk.decrypt(Buffer.from(ka), Buffer.from(c.slice(16)), Buffer.from(c.slice(0, 16)));
  assert.equal(typeof back === "bigint" ? back : BigInt(`0x${Buffer.from(back).toString("hex") || 0}`), x);
}
console.log("✓ three wallets onboarded; answers signed by Soda's on-chain committee; encryption matches Soda's SDK");

const contract = ethers.getCreateAddress({ from: alice.address, nonce: 0 }), iface = new ethers.Interface(M.artifact.abi);
const call = (from, fn, ...args) => ({ from: from.address, to: contract, data: iface.encodeFunctionData(fn, args) });
const join = async (who, key, price, room = 0, inviteKey = link.privateKey, named = who) => {
  const s = M.invite(inviteKey, S.MAINNET.chainId, contract, room, named.address);
  return call(who, "join", room, await S.encrypt(price, key, who.address), s.v, s.r, s.s);
};
const steps = [
  ["deploy", { from: alice.address, data: M.artifact.bytecode }, 1],
  ["Alice opens a room, budget 1500", call(alice, "create", await S.encrypt(1500, ka, alice.address), link.address), 1],
  ["Alice opens another with Bob's ciphertext", call(alice, "create", await S.encrypt(1500, kb, bob.address), link.address), 0],
  ["Alice reveals before Bob joins", call(alice, "reveal", 0), 0],
  ["Eve joins without the link", await join(eve, ke, 1, 0, eve.privateKey), 0],
  ["Eve joins with Bob's invitation signature", await join(eve, ke, 1, 0, link.privateKey, bob), 0],
  ["Bob joins, price 1200", await join(bob, kb, 1200), 1],
  ["Bob tries a second price", await join(bob, kb, 1400), 0],
  ["Eve takes a seat that is filled", await join(eve, ke, 1), 0],
  ["Eve reveals", call(eve, "reveal", 0), 0],
  ["Bob reveals", call(bob, "reveal", 0), 1],
  ["Alice reveals again", call(alice, "reveal", 0), 0],
  ["a room that does not exist", call(alice, "reveal", 7), 0],
];
const [block] = await p.send("eth_simulateV1", [{ blockStateCalls: [{ calls: steps.map((s) => s[1]) }], validation: false }, "latest"]);
const price = (await p.getFeeData()).gasPrice;
block.calls.forEach((r, i) => {
  const [name, , expected] = steps[i], ok = Number(r.status);
  assert.equal(ok, expected, `${name}: ${JSON.stringify(r.error ?? "accepted")}`);
  console.log(`✓ ${expected ? "" : "refused: "}${name}${ok ? `  ${ethers.formatEther(BigInt(r.gasUsed) * price)} ETH` : ""}`);
});
