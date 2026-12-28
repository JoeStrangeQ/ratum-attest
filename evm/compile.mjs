// Compile PrivateMatch.sol to evm/PrivateMatch.json (ABI, bytecode). The compiler version is pinned.
import { createRequire } from "node:module";
import { readFileSync, writeFileSync } from "node:fs";
const solc = createRequire(import.meta.url)("solc");
const at = (path) => new URL(path, import.meta.url), name = "PrivateMatch";
const out = JSON.parse(solc.compile(JSON.stringify({ language: "Solidity",
  sources: { [`${name}.sol`]: { content: readFileSync(at(`${name}.sol`), "utf8") } },
  settings: { evmVersion: "cancun", optimizer: { enabled: true, runs: 200 },
    outputSelection: { "*": { "*": ["abi", "evm.bytecode.object", "evm.deployedBytecode.object"] } } } }),
  { import: (path) => ({ contents: readFileSync(at(`../node_modules/${path}`), "utf8") }) }));
for (const e of out.errors ?? []) if (e.severity === "error") throw new Error(e.formattedMessage); else console.warn(e.formattedMessage);
const c = out.contracts[`${name}.sol`][name];
writeFileSync(at(`${name}.json`), JSON.stringify({ abi: c.abi, bytecode: `0x${c.evm.bytecode.object}`, deployed: `0x${c.evm.deployedBytecode.object}` }, null, 1) + "\n");
console.log(`evm/${name}.json: ${c.evm.deployedBytecode.object.length / 2} bytes on chain`);
