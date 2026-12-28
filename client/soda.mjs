// Talk to Soda's network from a browser or Node: onboarding, encryption, and signed results.
// Soda's own SDK needs Node's Buffer and forge; this is the part a web page needs, on WebCrypto. client/check.mjs
// tests it against that SDK.
import { ethers } from "ethers";

export const MAINNET = {
  chainId: 42161, rpc: "https://arb1.arbitrum.io/rpc", explorer: "https://arbiscan.io",
  verifier: "0x6CaB774Fb862eC36F5793d1f20266ca7B52ad79A", // Soda's decryption verifier: the source of the signer set
  service: "https://proxy.bubble.sodalabs.xyz", // refuses cross-origin calls, so a page goes through a relay
};
const { getBytes, hexlify, keccak256, concat, toBeHex } = ethers;
const base64 = (b) => btoa(String.fromCharCode(...b)), unbase64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const xor = (a, b) => a.map((x, i) => x ^ b[i]);

/** Soda's current committee, read from its contract on Arbitrum. */
export async function committee(provider, network = MAINNET) {
  const c = new ethers.Contract(network.verifier, ["function getSigners() view returns (address[])",
    "function getN() view returns (uint256)", "function getT() view returns (uint256)", "function domainSeparator() view returns (bytes32)"], provider);
  const [signers, n, t, domain] = await Promise.all([c.getSigners(), c.getN(), c.getT(), c.domainSeparator()]);
  return { signers: [...signers], n: Number(n), t: Number(t), domain };
}

/** Do these signatures over `digest` satisfy the committee? Strict, like Soda's contract: no unknown signers. */
export function quorum({ signers, n, t }, digest, signatures) {
  const seen = new Set();
  for (const s of signatures) {
    const b = getBytes(s);
    if (b.length !== 65) return false;
    const v = b[64] < 27 ? b[64] + 27 : b[64];
    let who;
    try { who = ethers.recoverAddress(digest, ethers.Signature.from({ r: hexlify(b.slice(0, 32)), s: hexlify(b.slice(32, 64)), v })); } catch { return false; }
    const at = signers.findIndex((x) => x.toLowerCase() === who.toLowerCase());
    if (at < 0) return false;
    seen.add(at);
  }
  const first = signers.length - n; // Soda's own keys are the last n
  const full = [...Array(n).keys()].filter((e) => { for (let p = e; p < first; p += n) if (!seen.has(p)) return false; return true; });
  return full.length >= t && full.some((e) => seen.has(first + e));
}

/** EIP-712 digest of `DecryptionResult(handles, outputs)`: what Soda signs and RatumAttest recomputes. */
export const resultDigest = (domain, handles, outputs) => keccak256(concat(["0x1901", domain, keccak256(concat([
  keccak256(ethers.toUtf8Bytes("DecryptionResult(uint256[] handles,bytes[] results)")),
  keccak256(concat(handles)), keccak256(concat(outputs.map((o) => keccak256(o))))]))]));

const post = (service, path, body) => fetch(`${service}/${path}`, { method: "POST", signal: AbortSignal.timeout(30_000),
  headers: { "content-type": "application/json" }, body: JSON.stringify(body) });

/** Get the wallet's encryption key. Costs a signature, no gas. The key arrives in two shares, encrypted to a one-time
 *  RSA key, and is refused unless the on-chain committee signed the answer: a relay cannot read or replace it. */
export async function onboard(signer, soda, service = MAINNET.service) {
  const address = await signer.getAddress();
  const { publicKey, privateKey } = await crypto.subtle.generateKey(
    { name: "RSA-OAEP", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" }, false, ["encrypt", "decrypt"]);
  const rsa = new Uint8Array(await crypto.subtle.exportKey("spki", publicKey));
  const signature = await signer.signTypedData({ name: "SodaLabs MPC", version: "1", chainId: 0 },
    { OnboardUser: [{ name: "rsaPublicKey", type: "bytes" }, { name: "address", type: "address" }] }, { rsaPublicKey: hexlify(rsa), address });
  const response = await post(service, "onboard", { address, rsa_public_key: base64(rsa), user_signature: base64(getBytes(signature)) });
  if (!response.ok) throw new Error(`Soda refused onboarding (${response.status})`);
  const body = await response.json(), shares = unbase64(body.rsa_ciphertexts);
  if (shares.length !== 512 || !quorum(soda, keccak256(shares), (body.mpc_signatures ?? []).map(unbase64)))
    throw new Error("Soda's committee did not sign this onboarding answer");
  const open = async (c) => new Uint8Array(await crypto.subtle.decrypt({ name: "RSA-OAEP" }, privateKey, c));
  return xor(await open(shares.slice(0, 256)), await open(shares.slice(256)));
}

/** Encrypt a uint64 for a contract call by `address`. The format is Soda's: AES(key, r) xor value, then r. */
export async function encrypt(value, key, address, r = crypto.getRandomValues(new Uint8Array(16))) {
  if (BigInt(value) < 0n || BigInt(value) >= 1n << 64n) throw new RangeError("not a uint64");
  const aes = await crypto.subtle.importKey("raw", key, "AES-CBC", false, ["encrypt"]);
  // One block of CBC with a zero IV is a plain AES block.
  const pad = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-CBC", iv: new Uint8Array(16) }, aes, r)).slice(0, 16);
  return { userAddress: address, ciphertext: BigInt(concat([xor(pad, getBytes(toBeHex(value, 16))), r])) };
}

/** Wait for the signed result of a contract's decryption request, and check it. */
export async function fetchResult(contract, id, handles, soda, service = MAINNET.service, network = MAINNET) {
  for (let tries = 0; ; tries++) {
    const response = await post(service, "get-decryption", { chain_id: network.chainId, contract_address: contract, user_decrypt_id: `0x${BigInt(id).toString(16)}` });
    const body = await response.json().catch(() => ({}));
    if (response.ok && body.success) {
      const [, outputs, signatures] = ethers.AbiCoder.defaultAbiCoder().decode(["uint256", "bytes[]", "bytes[]"], unbase64(body.tx_data));
      if (outputs.length !== handles.length || !quorum(soda, resultDigest(soda.domain, handles, outputs), signatures))
        throw new Error("the result is not signed by Soda's committee");
      return { handles, outputs: [...outputs], signatures: [...signatures] };
    }
    // 503: still computing. 404: the request may not have reached Soda yet.
    if (![404, 503].includes(response.status) || tries >= 40) throw new Error(`no result from Soda (${response.status})`);
    await new Promise((r) => setTimeout(r, 3000));
  }
}
