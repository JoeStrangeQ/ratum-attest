// Two people use the page in two separate browsers, for a yes and for a no. Free: see stand-in.mjs. Solana is a local
// validator with the compiled program. Needs Chrome, or CHROME=/path/to/browser. SHOTS=dir saves screenshots.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { chromium } from "playwright-core";
import { createServer } from "vite";
import { ethers } from "ethers";
import { Connection, Keypair, VersionedTransaction } from "@solana/web3.js";
import * as Sol from "../client/solana.mjs";
import { standIn, testCommittee } from "./stand-in.mjs";

const port = 21899, solanaRpc = `http://127.0.0.1:${port}`;
const validator = spawn("solana-test-validator", ["--reset", "--quiet", "--ledger", mkdtempSync(`${tmpdir()}/ledger-`), "--rpc-port", port, "--faucet-port", port + 9,
  "--gossip-port", port + 12, "--dynamic-port-range", `${port + 20}-${port + 60}`, "--bpf-program", Sol.PROGRAM.toBase58(), "build/ratum_attest.so"], { stdio: "ignore" });
const connection = new Connection(solanaRpc, "confirmed");
const browser = await chromium.launch(process.env.CHROME ? { executablePath: process.env.CHROME } : { channel: "chrome" });
const problems = [], pages = [];
try {
  for (let i = 0; ; i++) { try { await connection.getLatestBlockhash(); break; } catch (e) { if (i > 60) throw e; await new Promise((r) => setTimeout(r, 500)); } }
  const payer = Keypair.generate();
  await connection.confirmTransaction(await connection.requestAirdrop(payer.publicKey, 1e9));

  async function round(answer) {
    const chain = await standIn({ answer });
    Object.assign(process.env, { VITE_MATCH: chain.match, VITE_ARBITRUM_RPC: `${chain.url}/rpc`, VITE_SODA: chain.url, VITE_SOLANA_RPC: solanaRpc });
    const site = await createServer({ root: "app", configFile: "app/vite.config.js", logLevel: "error", server: { port: 5190 + answer, strictPort: true }, cacheDir: `../build/vite-${answer}` });
    await site.listen();
    const url = `http://localhost:${5190 + answer}/`;
    async function person(name, viewport) {
      const wallet = ethers.Wallet.createRandom(), context = await browser.newContext({ viewport }), page = await context.newPage();
      page.setDefaultTimeout(15_000); pages.push([name, page]);
      page.on("pageerror", (e) => problems.push(`${name}: ${e.message}`));
      page.on("console", (m) => { if (m.type() === "error") problems.push(`${name}: ${m.text()}`); });
      let reject = false;
      await page.exposeFunction("walletRequest", async (method, params = []) => {
        try {
          if (reject && method === "eth_requestAccounts") { reject = false; return { error: { code: 4001, message: "User rejected the request." } }; }
          if (method === "eth_requestAccounts" || method === "eth_accounts") return { ok: [wallet.address.toLowerCase()] };
          if (method === "eth_chainId") return { ok: "0xa4b1" };
          if (method === "eth_signTypedData_v4") { const { domain, types, message } = JSON.parse(params[1]); delete types.EIP712Domain; return { ok: await wallet.signTypedData(domain, types, message) }; }
          return { ok: await chain.rpc(method, params) };
        } catch (e) { return { error: { code: e.code ?? -32000, message: e.message, data: e.data } }; }
      });
      await page.exposeFunction("solanaSend", async (bytes) => { const tx = VersionedTransaction.deserialize(Uint8Array.from(bytes)); tx.sign([payer]); return connection.sendTransaction(tx); });
      await page.addInitScript((key) => {
        window.ethereum = { async request({ method, params }) { const r = await window.walletRequest(method, params); if (r.error) throw r.error; return r.ok; }, on() {}, removeListener() {} };
        window.phantom = { solana: { publicKey: { toString: () => key }, async connect() {}, async signAndSendTransaction(tx) { return { signature: await window.solanaSend([...tx.serialize()]) }; } } };
      }, payer.publicKey.toBase58());
      return { page, declineNext: () => { reject = true; }, sees: (text) => page.getByRole("heading", { name: text }).waitFor({ timeout: 40_000 }),
        click: (name) => page.getByRole("button", { name }).click(),
        shot: async (n) => {
          assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${n} is wider than the screen`);
          if (process.env.SHOTS) await page.screenshot({ path: `${process.env.SHOTS}/${n}.png`, fullPage: true });
        } };
    }
    const [alice, bob, eve] = await Promise.all([person("Alice", { width: 1100, height: 900 }), person("Bob", { width: 375, height: 720 }), person("Eve", { width: 375, height: 720 })]);

    await alice.page.goto(url); await alice.sees("Open a room"); await alice.shot(`${answer}-1-alice`);
    await alice.page.getByLabel("Your budget").fill("1,500");
    alice.declineNext(); await alice.click("Encrypt and open the room");
    await alice.page.getByRole("alert").filter({ hasText: "You declined" }).waitFor();
    await alice.click("Encrypt and open the room"); await alice.sees("Send Bob this link"); await alice.shot(`${answer}-2-link`);
    const link = await alice.page.getByLabel("Invitation link").inputValue();

    await bob.page.goto(link); await bob.sees("Alice invited you"); await bob.shot(`${answer}-3-bob`);
    await eve.page.goto(link); await eve.sees("Alice invited you");
    await bob.page.getByLabel("Your price").fill(answer ? "1200" : "1800"); await bob.click("Encrypt and answer");
    await Promise.all([bob.sees("Both numbers are in"), alice.sees("Both numbers are in")]);
    await bob.shot(`${answer}-4-ready`);
    await bob.click("Reveal the answer");
    const words = answer ? "Yes, you have a deal" : "No deal";
    await Promise.all([bob.sees(words), alice.sees(words), eve.sees(words)]); // the answer is public; the numbers are not
    await alice.click("Check it for free"); await alice.page.getByText("accepts these signatures").waitFor();
    await alice.shot(`${answer}-5-answer`);
    await alice.click("Record on Solana");
    const onSolana = (p) => p.page.getByText("The answer is on Solana").waitFor({ timeout: 20_000 });
    await onSolana(alice); await bob.page.reload(); await onSolana(bob);
    await bob.shot(`${answer}-6-solana`);

    const committee = Sol.committeeAddress(testCommittee), found = await connection.getProgramAccounts(Sol.PROGRAM);
    const results = found.map((a) => Sol.readResult(a.account, committee)).filter(Boolean);
    assert.ok(results.some((r) => BigInt(r.outputs[0]) === BigInt(answer)));
    console.log(`✓ ${words}: two browsers, one link, recorded on Solana`);
    await Promise.all([alice, bob, eve].map((p) => p.page.context().close())); pages.length = 0;
    await site.close(); chain.close();
  }
  await round(1); await round(0);
  // The page is asked for a missing favicon and reads a declined wallet request; nothing else may go wrong.
  const real = problems.filter((p) => !/favicon|404/.test(p));
  assert.deepEqual(real, []);
} catch (e) {
  for (const [name, page] of pages) console.log(`--- ${name} sees:\n${await page.locator("main").innerText().catch(() => "nothing")}`);
  console.log(problems); throw e;
} finally { await browser.close(); validator.kill(); }
process.exit(0);
