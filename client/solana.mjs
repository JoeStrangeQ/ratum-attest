// Instructions for RatumAttest. Works in a browser and in Node.
import { PublicKey, SystemProgram, TransactionInstruction } from "@solana/web3.js";
import { ethers } from "ethers";
const { getBytes, concat, keccak256 } = ethers;

export const PROGRAM = new PublicKey("Ds4s81AMjtDu249ZPpqYxvoWhjr5Ry2MsW7PXjekJDem");
const utf8 = (s) => new TextEncoder().encode(s);
const pda = (...seeds) => PublicKey.findProgramAddressSync(seeds, PROGRAM)[0];
const data = (tag, ...parts) => Buffer.from(getBytes(concat([new Uint8Array(tag), ...parts])));
const content = (c) => concat([c.domain, new Uint8Array([c.n, c.t]), ...c.signers]);

/** Address of a committee: a hash of its domain, sizes and signers. */
export const committeeAddress = (c) => pda(utf8("signers"), getBytes(keccak256(content(c))));
/** Address of what that committee signed for these handles, in this order. */
export const resultAddress = (committee, handles) => pda(utf8("result"), committee.toBytes(), getBytes(keccak256(concat(handles))));

const keys = (payer, ...rest) => [{ pubkey: payer, isSigner: true, isWritable: true },
  ...rest.map(([pubkey, isWritable]) => ({ pubkey, isSigner: false, isWritable })), { pubkey: SystemProgram.programId, isSigner: false, isWritable: false }];

export const register = (payer, c) => new TransactionInstruction({ programId: PROGRAM,
  keys: keys(payer, [committeeAddress(c), true]), data: data([0], content(c)) });
export const attest = (payer, committee, { handles, outputs, signatures }) => new TransactionInstruction({ programId: PROGRAM,
  keys: keys(payer, [resultAddress(committee, handles), true], [committee, false]), data: data([1, handles.length], ...handles, ...outputs, ...signatures) });

/** What the program recorded, or null. `info` is from `connection.getAccountInfo(resultAddress(...))`. */
export function readResult(info, committee) {
  if (!info || !info.owner.equals(PROGRAM)) return null;
  const d = info.data, view = new DataView(d.buffer, d.byteOffset, d.length), count = d[48];
  if (new TextDecoder().decode(d.subarray(0, 8)) !== "RATRSLT1" || !committee.equals(new PublicKey(d.subarray(8, 40))) || d.length !== 56 + 64 * count) return null;
  const word = (i) => ethers.hexlify(d.subarray(56 + 32 * i, 88 + 32 * i)), range = [...Array(count).keys()];
  return { slot: view.getBigUint64(40, true), handles: range.map(word), outputs: range.map((i) => word(count + i)) };
}

/** Wait for a transaction by asking, not over a WebSocket: public servers drop those. */
export async function confirmed(connection, signature, lastValidBlockHeight) {
  for (;;) {
    const { value: [status] } = await connection.getSignatureStatuses([signature]).catch(() => ({ value: [] }));
    if (status?.err) throw new Error(`Solana refused the transaction: ${JSON.stringify(status.err)}`);
    if (status && status.confirmationStatus !== "processed") return signature;
    if (!status && await connection.getBlockHeight().catch(() => 0) > lastValidBlockHeight + 20) throw new Error("The Solana transaction expired. Try again.");
    await new Promise((r) => setTimeout(r, 1500));
  }
}
