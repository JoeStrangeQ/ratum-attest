// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.26;

import "@sodalabs/bubble-core-contracts/contracts/bubble/MpcCore.sol";
import "@sodalabs/bubble-core-contracts/contracts/bubble/DecryptionCaller.sol";

/// @notice Does Alice's budget cover Bob's price? Both are encrypted; Soda's network compares them and reveals only
///         yes (1) or no (0). Its evaluators sign that answer, and RatumAttest makes it available to any Solana
///         program. Holds no funds, has no owner, and serves any number of rooms.
contract PrivateMatch is DecryptionCaller {
    /// Soda's selector for a result that is fetched, not sent back to this contract: it goes to Solana.
    bytes4 private constant PULL_ONLY = 0xffffffff;

    struct Room {
        address alice;
        address bob;
        /// Address of the one-time key in the invitation link.
        address invite;
        bool revealed;
        uint256 budget;
        /// The handle of the answer. A Solana program pins this before the reveal.
        uint256 answer;
        uint256 decryptID;
    }

    Room[] private rooms;

    event Created(uint256 indexed room, address indexed alice);
    event Joined(uint256 indexed room, address indexed bob, uint256 answer);
    event Revealed(uint256 indexed room, uint256 decryptID);

    error NotAllowed();
    error WrongState();

    function getRoom(uint256 id) external view returns (Room memory) {
        return rooms[id];
    }

    function create(itUint64 calldata budget, address invite) external returns (uint256 id) {
        if (budget.userAddress != msg.sender || invite == address(0)) revert NotAllowed();
        gtUint64 value = MpcCore.validateCiphertext(budget);
        MpcCore.permitThis(value);
        id = rooms.length;
        Room storage r = rooms.push();
        r.alice = msg.sender;
        r.invite = invite;
        r.budget = gtUint64.unwrap(value);
        emit Created(id, msg.sender);
    }

    /// What the invitation key signs. It names the joining wallet, so a copied transaction is useless to others.
    function invitation(uint256 id, address bob) public view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32",
            keccak256(abi.encode(block.chainid, address(this), id, bob))));
    }

    /// One price per room, so nobody can search for the budget by trying again.
    function join(uint256 id, itUint64 calldata price, uint8 v, bytes32 r, bytes32 s) external {
        Room storage room = rooms[id];
        if (price.userAddress != msg.sender) revert NotAllowed();
        if (ecrecover(invitation(id, msg.sender), v, r, s) != room.invite) revert NotAllowed();
        if (room.bob != address(0)) revert WrongState();
        gtBool covered = MpcCore.ge(gtUint64.wrap(room.budget), MpcCore.validateCiphertext(price));
        // Soda's mux returns its last argument when the bit is 1. Simulation cannot check this; a real round does.
        gtUint64 answer = MpcCore.mux(covered, uint64(0), MpcCore.setPublic64(1));
        MpcCore.permitThis(answer);
        room.bob = msg.sender;
        room.answer = gtUint64.unwrap(answer);
        emit Joined(id, msg.sender, room.answer);
    }

    /// Either side may ask for the answer, once. Neither number can ever be decrypted.
    function reveal(uint256 id) external {
        Room storage room = rooms[id];
        if (msg.sender != room.alice && msg.sender != room.bob) revert NotAllowed();
        if (room.bob == address(0) || room.revealed) revert WrongState();
        room.revealed = true;
        uint256[] memory handles = new uint256[](1);
        handles[0] = room.answer;
        room.decryptID = requestDecryption(handles, PULL_ONLY);
        emit Revealed(id, room.decryptID);
    }
}
