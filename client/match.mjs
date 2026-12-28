// Alice and Bob's room on Arbitrum. See evm/PrivateMatch.sol.
import { ethers } from "ethers";
import artifact from "../evm/PrivateMatch.json" with { type: "json" };
export { artifact };
export const at = (address, runner) => new ethers.Contract(address, artifact.abi, runner);

/** The invitation key's permission for one wallet to join one room. The key is in the link; it never holds funds. */
export function invite(inviteKey, chainId, contract, room, bob) {
  const inner = ethers.keccak256(ethers.AbiCoder.defaultAbiCoder().encode(["uint256", "address", "uint256", "address"], [chainId, contract, room, bob]));
  return new ethers.SigningKey(inviteKey).sign(ethers.hashMessage(ethers.getBytes(inner)));
}
