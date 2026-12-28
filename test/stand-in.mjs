// A stand-in for Arbitrum and Soda's service, for tests that must not spend anything. Transactions are never sent:
// they are replayed on the live chain state with eth_simulateV1, so Soda's real contracts judge them. Onboarding is
// Soda's real service. Only the last step is imitated: test keys take the evaluators' place and sign `answer`.
import { createServer } from "node:http";
import { ethers } from "ethers";
import * as S from "../client/soda.mjs";
import { artifact } from "../client/match.mjs";

const wallets = Array.from({ length: 6 }, (_, i) => new ethers.Wallet(ethers.toBeHex(ethers.toBigInt(new Uint8Array(32).fill(i + 1)), 32)));
export const testCommittee = { signers: wallets.map((w) => w.address), n: 3, t: 2, domain: "0x" + "22".repeat(32) };
const sign = (digest) => [0, 1, 3, 4].map((i) => { const s = wallets[i].signingKey.sign(digest); return ethers.concat([s.r, s.s, new Uint8Array([s.yParity])]); });
const b64 = (h) => Buffer.from(ethers.getBytes(h)).toString("base64");
const getters = new ethers.Interface(["function getSigners() view returns (address[])", "function getN() view returns (uint256)",
  "function getT() view returns (uint256)", "function domainSeparator() view returns (bytes32)"]);
const room = new ethers.Interface(artifact.abi);

export async function standIn({ answer }) {
  const deployer = ethers.Wallet.createRandom().address, match = ethers.getCreateAddress({ from: deployer, nonce: 0 });
  const mined = [{ from: deployer, data: artifact.bytecode }], receipts = new Map();
  const live = async (method, params, tries = 0) => {
    const r = await (await fetch(S.MAINNET.rpc, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }) })).json();
    if (r.error?.code === 429 && tries < 6) { await new Promise((k) => setTimeout(k, 500 * 2 ** tries)); return live(method, params, tries + 1); }
    if (r.error) throw r.error;
    return r.result;
  };
  const after = async (call) => (await live("eth_simulateV1", [{ blockStateCalls: [{ calls: [...mined, call] }], validation: false }, "latest"]))[0].calls.at(-1);
  const reads = new Map(); // a read has one answer until the next transaction
  const read = (call) => { const k = `${mined.length} ${JSON.stringify(call)}`; if (!reads.has(k)) reads.set(k, after(call).catch((e) => { reads.delete(k); throw e; })); return reads.get(k); };
  const failed = (r) => ({ code: 3, message: "execution reverted", data: r.returnData ?? "0x" });

  async function rpc(method, params) {
    if (method === "eth_call" || method === "eth_estimateGas") {
      const { from, to, data } = params[0];
      if (to?.toLowerCase() === S.MAINNET.verifier.toLowerCase()) {
        const f = getters.parseTransaction({ data }).name, c = testCommittee;
        return getters.encodeFunctionResult(f, [{ getSigners: c.signers, getN: c.n, getT: c.t, domainSeparator: c.domain }[f]]);
      }
      const r = await read({ from, to, data });
      if (r.status !== "0x1") throw failed(r);
      return method === "eth_call" ? r.returnData : r.gasUsed;
    }
    if (method === "eth_sendTransaction") {
      const { from, to, data } = params[0], r = await after({ from, to, data });
      if (r.status !== "0x1") throw failed(r);
      mined.push({ from, to, data });
      const hash = ethers.id(`tx ${mined.length}`), blockHash = ethers.id("block"), at = { blockHash, blockNumber: "0x1", transactionHash: hash, transactionIndex: "0x0" };
      receipts.set(hash, { ...at, from, to, contractAddress: null, status: "0x1", type: "0x2", gasUsed: r.gasUsed, cumulativeGasUsed: r.gasUsed, effectiveGasPrice: "0x1",
        logsBloom: "0x" + "00".repeat(256), logs: r.logs.map((l, i) => ({ ...l, ...at, logIndex: ethers.toQuantity(i), removed: false })) });
      return hash;
    }
    if (method === "eth_getTransactionReceipt") return receipts.get(params[0]) ?? null;
    if (method === "eth_getTransactionByHash") { const r = receipts.get(params[0]); return r && { ...r, hash: params[0], input: "0x", nonce: "0x0", value: "0x0", gas: "0x1", gasPrice: "0x1", chainId: "0xa4b1", v: "0x0", r: "0x" + "11".repeat(32), s: "0x" + "11".repeat(32) }; }
    return live(method, params);
  }
  async function service(path, body) {
    if (path === "/onboard") {
      const r = await fetch(`${S.MAINNET.service}/onboard`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
      const b = await r.json();
      if (r.ok) b.mpc_signatures = sign(ethers.keccak256(Buffer.from(b.rsa_ciphertexts, "base64"))).map(b64);
      return [r.status, b];
    }
    for (let id = 0; id < 9; id++) {
      const r = room.decodeFunctionResult("getRoom", await rpc("eth_call", [{ to: match, data: room.encodeFunctionData("getRoom", [id]) }]))[0];
      if (!r.revealed || r.decryptID !== BigInt(body.user_decrypt_id)) continue;
      const handles = [ethers.toBeHex(r.answer, 32)], outputs = [ethers.toBeHex(answer, 32)];
      const signatures = sign(S.resultDigest(testCommittee.domain, handles, outputs));
      return [200, { success: true, tx_data: b64(ethers.AbiCoder.defaultAbiCoder().encode(["uint256", "bytes[]", "bytes[]"], [r.decryptID, outputs, signatures])) }];
    }
    return [404, { error: "not found" }];
  }
  const server = createServer(async (q, a) => {
    a.setHeader("access-control-allow-origin", "*"); a.setHeader("access-control-allow-headers", "*");
    if (q.method === "OPTIONS") return a.end();
    let text = ""; for await (const c of q) text += c;
    const body = JSON.parse(text);
    if (q.url !== "/rpc") {
      const [status, b] = await service(q.url, body).catch((e) => [404, { error: String(e.message) }]);
      a.statusCode = status; return a.end(JSON.stringify(b));
    }
    const one = async (x) => { try { return { jsonrpc: "2.0", id: x.id, result: await rpc(x.method, x.params) }; } catch (error) { return { jsonrpc: "2.0", id: x.id, error: { code: error.code ?? -32000, message: error.message, data: error.data } }; } };
    a.end(JSON.stringify(Array.isArray(body) ? await Promise.all(body.map(one)) : await one(body)));
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return { match, rpc, url: `http://127.0.0.1:${server.address().port}`, close: () => server.close() };
}
