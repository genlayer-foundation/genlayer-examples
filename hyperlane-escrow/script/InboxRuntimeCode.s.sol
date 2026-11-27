// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {GenLayerInbox} from "../src/GenLayerInbox.sol";
import {IConsensusMain, IFeeManager} from "../src/GenLayerConsensus.sol";
import {Addresses} from "./Addresses.sol";

/// Prints GenLayerInbox's runtime code with the live constructor arguments, for simulating it on the
/// real chain with eth_call state overrides (anvil cannot run GenLayer consensus: it lacks the
/// Arbitrum precompiles). Used by script/simulate-inbox.sh.
contract InboxRuntimeCode is Script {
    function run() external {
        GenLayerInbox inbox = new GenLayerInbox(
            Addresses.GENLAYER_MAILBOX,
            IConsensusMain(Addresses.BRADBURY_CONSENSUS_MAIN),
            IFeeManager(Addresses.BRADBURY_FEE_MANAGER),
            Addresses.GENLAYER_ISM_FROM_BASE_SEPOLIA,
            Addresses.EXECUTION_BUDGET_PER_ROUND
        );
        console.logBytes(address(inbox).code);
    }
}
