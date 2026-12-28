import { Buffer } from "buffer";
import { ethers } from "ethers";
import { Connection, TransactionMessage, VersionedTransaction, PublicKey } from "@solana/web3.js";
import * as S from "../client/soda.mjs";
import * as M from "../client/match.mjs";
import * as Sol from "../client/solana.mjs";
import deployed from "../deploy/mainnet.json";
globalThis.Buffer ??= Buffer;

const setting = (name, fallback) => import.meta.env[`VITE_${name}`] || fallback;
const MATCH = setting("MATCH", deployed.privateMatch);
const SERVICE = new URL(setting("SODA", "/soda"), location.href).href.replace(/\/$/, ""); // relay; every answer is checked here
const evm = new ethers.JsonRpcProvider(setting("ARBITRUM_RPC", S.MAINNET.rpc), S.MAINNET.chainId, { staticNetwork: true });
const solana = new Connection(setting("SOLANA_RPC", "https://solana-rpc.publicnode.com"), "confirmed");
// Pays for free simulations, on paper only.
const PAPER = new PublicKey("9C2yPNeUYNnKGCgPboChtkwxMKPo3RPhyrP64oFxDtc7");

const $ = (s) => document.querySelector(s);
const view = $("#view");
let wallet, sodaKey, result, busy = false, shown = "";

// The link carries the room and the invitation key after "#", which browsers do not send to any server.
const place = () => { const p = new URLSearchParams(location.hash.slice(1)); return { room: p.get("room"), key: p.get("key") }; };
const link = (room, key) => `${location.origin}${location.pathname}#room=${room}&key=${key}`;

const REASONS = [
  [(e) => e.code === "ACTION_REJECTED" || e.code === 4001 || /user rejected/i.test(e.message), "You declined the request in your wallet. Nothing was sent."],
  [(e) => e.code === "INSUFFICIENT_FUNDS" || /insufficient funds/i.test(e.message), "This wallet needs a little ETH on Arbitrum One for gas. A few cents is plenty."],
  [(e) => e.code === "CALL_EXCEPTION", "The room refused this. The link may be incomplete, or someone may already have joined."],
  [(e) => /fetch|network|timeout|aborted|too many requests/i.test(e.message), "A network did not answer. Nothing is lost; try again."],
];
const explain = (e) => { console.warn(e); return REASONS.find(([test]) => test(e))?.[1] ?? e.message; };

async function run(button, work, stay = false) {
  if (busy) return;
  busy = true; $("#error").hidden = true;
  const say = (text) => { button.textContent = text; }, before = button.textContent;
  button.disabled = true;
  try { await work(say); if (!stay) shown = ""; } catch (e) { $("#error").textContent = explain(e); $("#error").hidden = false; button.textContent = before; }
  busy = false; button.disabled = false;
  await refresh();
}

async function connect() {
  if (!globalThis.ethereum) throw new Error("No Ethereum wallet found. Open this page in a browser with MetaMask, Rabby or a similar wallet.");
  const p = new ethers.BrowserProvider(globalThis.ethereum, "any");
  await p.send("eth_requestAccounts", []);
  const chainId = ethers.toQuantity(S.MAINNET.chainId);
  if (await p.send("eth_chainId", []) !== chainId) {
    try { await p.send("wallet_switchEthereumChain", [{ chainId }]); } catch (e) {
      if ((e.error?.code ?? e.code) !== 4902 && !/unrecognized chain/i.test(e.message)) throw e;
      await p.send("wallet_addEthereumChain", [{ chainId, chainName: "Arbitrum One", rpcUrls: [S.MAINNET.rpc],
        nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 }, blockExplorerUrls: [S.MAINNET.explorer] }]);
    }
  }
  const signer = await p.getSigner(), address = await signer.getAddress();
  if (wallet?.address !== address) sodaKey = undefined;
  return (wallet = { signer, address });
}
async function encrypted(amount, say) {
  if (!/^\d+$/.test(amount) || BigInt(amount) >= 1n << 64n) throw new Error("Enter a whole number.");
  say("Connecting…");
  const { signer, address } = await connect();
  if (!sodaKey) { say("Sign to get your encryption key…"); sodaKey = await S.onboard(signer, await S.committee(evm), SERVICE); }
  return S.encrypt(amount, sodaKey, address);
}
const send = async (say, tx) => { say("Confirm in your wallet…"); const sent = await tx(); say("Waiting for Arbitrum…"); return evm.waitForTransaction(sent.hash, 1, 120_000); };

const amountForm = (label, action, work) => {
  view.insertAdjacentHTML("beforeend", `<form><label>${label}<input name="amount" inputmode="numeric" autocomplete="off" placeholder="e.g. 1500" required></label><p class="soft">Costs one signature and a fraction of a cent of gas.</p><button>${action}</button></form>`);
  const form = view.querySelector("form"); form.style.cssText = "display:grid;gap:16px";
  form.onsubmit = (e) => { e.preventDefault(); const amount = form.amount.value.replace(/[\s,]/g, ""); run(form.querySelector("button"), (say) => work(amount, say)); };
};
const progress = (step) => $("#progress").querySelectorAll("li").forEach((li, i) => { li.classList.toggle("done", i < step); i === step ? li.setAttribute("aria-current", "step") : li.removeAttribute("aria-current"); });
const heading = (title, text) => { view.innerHTML = `<h2></h2><p class="soft"></p>`; view.children[0].textContent = title; view.children[1].textContent = text; };

const VIEWS = {
  soon() { progress(0); heading("Not open yet", "The rooms contract is not on Arbitrum yet. The code and a free rehearsal are in the repository."); },
  missing() { progress(0); heading("This room does not exist", "Check that you copied the whole link."); },
  create() {
    progress(0); heading("Open a room", "You are Alice. Enter the most you would pay, then send Bob a link.");
    amountForm("Your budget", "Encrypt and open the room", async (amount, say) => {
      const value = await encrypted(amount, say), key = ethers.hexlify(crypto.getRandomValues(new Uint8Array(32)));
      const receipt = await send(say, () => M.at(MATCH, wallet.signer).create(value, ethers.computeAddress(key)));
      const room = receipt.logs.map((l) => M.at(MATCH).interface.parseLog(l)).find((l) => l?.name === "Created").args.room;
      localStorage.setItem(`room ${room}`, key);
      history.replaceState(null, "", link(room, key));
    });
  },
  waiting({ room, key }) {
    progress(1); heading("Send Bob this link", "Only the holder of this link can answer, once. This page continues when they do.");
    view.insertAdjacentHTML("beforeend", `<div class="row"><input readonly aria-label="Invitation link"><button>Copy link</button></div><button class="plain">I am Bob</button>`);
    const [copy, bob] = view.querySelectorAll("button"), box = view.querySelector("input");
    box.value = link(room, key); box.onfocus = () => box.select();
    copy.onclick = async () => { try { await navigator.clipboard.writeText(box.value); copy.textContent = "Copied"; } catch { box.focus(); } };
    bob.onclick = () => { localStorage.removeItem(`room ${room}`); refresh(); };
  },
  join({ room, key }) {
    progress(1); heading("Alice invited you", "You are Bob. Enter the least you would accept. You get one try, and Alice will not see your number.");
    if (!key) { view.children[1].textContent = "This link is incomplete. Ask Alice for the whole link."; return; }
    amountForm("Your price", "Encrypt and answer", async (amount, say) => {
      const value = await encrypted(amount, say), s = M.invite(key, S.MAINNET.chainId, MATCH, room, wallet.address);
      await send(say, () => M.at(MATCH, wallet.signer).join(room, value, s.v, s.r, s.s));
    });
  },
  ready({ room }) {
    progress(2); heading("Both numbers are in", "Alice or Bob can now ask for the answer. Only yes or no can ever be revealed.");
    view.insertAdjacentHTML("beforeend", `<button>Reveal the answer</button>`);
    view.querySelector("button").onclick = (e) => run(e.target, async (say) => {
      say("Connecting…"); await connect(); await send(say, () => M.at(MATCH, wallet.signer).reveal(room));
    });
  },
  computing() { progress(2); heading("Soda's evaluators are working", "They decrypt only the answer, and sign it. This usually takes a few seconds."); },
  async answer({ handle }) {
    const yes = BigInt(result.outputs[0]) === 1n;
    progress(3); heading("", "");
    view.children[0].className = "answer";
    view.children[0].textContent = yes ? "Yes, you have a deal" : "No deal";
    view.children[1].textContent = `The budget ${yes ? "covers" : "does not cover"} the price. ${result.signatures.length} signatures from Soda's evaluators, checked in this page.`;
    const soda = await S.committee(evm), committee = Sol.committeeAddress(soda), address = Sol.resultAddress(committee, [handle]);
    const recorded = Sol.readResult(await solana.getAccountInfo(address), committee);
    const link = `<a target="_blank" rel="noreferrer" href="https://solscan.io/account/${address}">${address}</a>`;
    if (recorded) return view.insertAdjacentHTML("beforeend", `<p>The answer is on Solana. Any program there can use it:<br>${link}</p>`);
    view.insertAdjacentHTML("beforeend", `<p>Now hand it to Solana, where any program can use it.</p><div class="row"><button>Record on Solana</button><button class="plain">Check it for free</button></div><p class="soft" id="note">Recording costs about 0.0007 SOL. Anyone may do it.</p>`);
    const [record, check] = view.querySelectorAll("button"), note = $("#note");
    const build = async (payer) => {
      const known = await solana.getAccountInfo(committee), { blockhash, lastValidBlockHeight } = await solana.getLatestBlockhash();
      const instructions = [...(known ? [] : [Sol.register(payer, soda)]), Sol.attest(payer, committee, result)];
      return { tx: new VersionedTransaction(new TransactionMessage({ payerKey: payer, instructions, recentBlockhash: blockhash }).compileToV0Message()), blockhash, lastValidBlockHeight };
    };
    check.onclick = () => run(check, async (say) => {
      say("Asking Solana…");
      const { value } = await solana.simulateTransaction((await build(PAPER)).tx, { sigVerify: false, replaceRecentBlockhash: true });
      if (value.err) throw new Error(`Solana refused the answer: ${JSON.stringify(value.err)}`);
      note.textContent = "The Solana program accepts these signatures. Nothing was sent.";
      say("Checked ✓");
    }, true);
    record.onclick = () => run(record, async (say) => {
      const phantom = globalThis.phantom?.solana ?? globalThis.solana;
      if (!phantom) throw new Error("No Solana wallet found. You can still check the answer for free.");
      say("Confirm in your wallet…");
      await phantom.connect();
      const { tx, ...life } = await build(new PublicKey(phantom.publicKey.toString()));
      const { signature } = await phantom.signAndSendTransaction(tx);
      say("Waiting for Solana…");
      const { value } = await solana.confirmTransaction({ signature, ...life });
      if (value.err) throw new Error("Solana refused the transaction.");
    });
  },
};

async function refresh() {
  if (busy || document.hidden) return;
  const { room, key } = place();
  let next = "create", args = { room, key };
  if (!MATCH) next = "soon";
  else if (room !== null) {
    let r;
    try { r = await M.at(MATCH, evm).getRoom(room); } catch (e) {
      if (e.code !== "CALL_EXCEPTION") return; // a network hiccup: keep what is shown
    }
    if (busy) return;
    if (!r) next = "missing";
    else if (r.bob === ethers.ZeroAddress) next = localStorage.getItem(`room ${room}`) ? "waiting" : "join";
    else if (!r.revealed) next = "ready";
    else {
      args.handle = ethers.toBeHex(r.answer, 32);
      if (result?.handles[0] !== args.handle) {
        if (shown !== `computing ${room}`) { shown = `computing ${room}`; VIEWS.computing(); }
        try { result = await S.fetchResult(MATCH, r.decryptID, [args.handle], await S.committee(evm), SERVICE); }
        catch (e) { $("#error").textContent = explain(e); $("#error").hidden = false; return; }
      }
      next = "answer";
    }
  }
  const id = `${next} ${room}`;
  if (id === shown) return;
  shown = id;
  await VIEWS[next](args);
}
document.addEventListener("visibilitychange", () => refresh());
addEventListener("hashchange", () => { shown = ""; refresh(); });
await refresh();
(async () => { for (;;) { await new Promise((r) => setTimeout(r, 4000)); await refresh(); } })();
