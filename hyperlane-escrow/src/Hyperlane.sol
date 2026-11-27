// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// The two parts of Hyperlane's Mailbox this example uses.
interface IMailbox {
    function dispatch(uint32 destinationDomain, bytes32 recipientAddress, bytes calldata messageBody)
        external
        payable
        returns (bytes32 messageId);

    function quoteDispatch(uint32 destinationDomain, bytes32 recipientAddress, bytes calldata messageBody)
        external
        view
        returns (uint256 fee);
}

/// What a contract must implement to receive Hyperlane messages.
interface IMessageRecipient {
    function handle(uint32 origin, bytes32 sender, bytes calldata body) external payable;
}

/// Hyperlane domain ids are the chain ids for both chains used here.
library Domains {
    uint32 internal constant BASE_SEPOLIA = 84532;
    uint32 internal constant GENLAYER_TESTNET = 4221;
}

function toBytes32(address a) pure returns (bytes32) {
    return bytes32(uint256(uint160(a)));
}
