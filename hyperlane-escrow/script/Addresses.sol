// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// Live addresses used by the example (read on chain 27 Nov 2026).
library Addresses {
    // Base Sepolia (84532)
    address internal constant BASE_SEPOLIA_MAILBOX = 0x6966b0E55883d49BFB24539356a2f8A673E02039;
    /// Checks messages from GenLayer Chain Testnet arriving on Base Sepolia.
    address internal constant BASE_SEPOLIA_ISM_FROM_GENLAYER = 0x20952b72Cc55c6e16C90D29C9AACBD03eeF56C64;

    // GenLayer Chain Testnet (4221)
    address internal constant GENLAYER_MAILBOX = 0x6Ee210B4c78D03cE422da56ccfA7f89e7bCfDc38;
    /// Hyperlane's Base Sepolia validator set (Abacus Works, 1 of 1), deployed on 4221.
    address internal constant GENLAYER_ISM_FROM_BASE_SEPOLIA = 0x83C5D8d82cA30c0d45007BE15ce480674CAA3Cc7;
    /// Testnet Bradbury, through its AddressManager 0x0192C6C9482251790965B7136352B26234d81d79.
    address internal constant BRADBURY_CONSENSUS_MAIN = 0x0f4F0e05475723790E4a2ed0598370783C300926;
    address internal constant BRADBURY_FEE_MANAGER = 0x8E8B6194020dB1CbEf9C6c9dcFeE8FfF1e5E33c3;

    /// GEN budget per round for running the judge (web page + LLM). Unspent fees are refunded.
    uint256 internal constant EXECUTION_BUDGET_PER_ROUND = 1e16;
}
