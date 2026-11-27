// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {GenLayerInbox} from "../src/GenLayerInbox.sol";
import {Escrow} from "../src/Escrow.sol";
import {IConsensusMain, IFeeManager} from "../src/GenLayerConsensus.sol";
import {IMailbox, Domains} from "../src/Hyperlane.sol";
import {Addresses} from "./Addresses.sol";

/// Step 1, on GenLayer Chain Testnet:
///   forge script script/Deploy.s.sol:DeployInbox --rpc-url genlayer_testnet --broadcast --private-key $PRIVATE_KEY
contract DeployInbox is Script {
    function run() external returns (GenLayerInbox inbox) {
        require(block.chainid == Domains.GENLAYER_TESTNET, "run on GenLayer Chain Testnet");
        vm.startBroadcast();
        inbox = new GenLayerInbox(
            Addresses.GENLAYER_MAILBOX,
            IConsensusMain(Addresses.BRADBURY_CONSENSUS_MAIN),
            IFeeManager(Addresses.BRADBURY_FEE_MANAGER),
            Addresses.GENLAYER_ISM_FROM_BASE_SEPOLIA,
            Addresses.EXECUTION_BUDGET_PER_ROUND
        );
        vm.stopBroadcast();
        console.log("GenLayerInbox", address(inbox));
    }
}

/// Step 3, on Base Sepolia, once the judge is deployed:
///   INBOX=0x... JUDGE=0x... forge script script/Deploy.s.sol:DeployEscrow --rpc-url base_sepolia --broadcast --private-key $PRIVATE_KEY
contract DeployEscrow is Script {
    function run() external returns (Escrow escrow) {
        require(block.chainid == Domains.BASE_SEPOLIA, "run on Base Sepolia");
        address inbox = vm.envAddress("INBOX");
        address judge = vm.envAddress("JUDGE");
        vm.startBroadcast();
        escrow = new Escrow(IMailbox(Addresses.BASE_SEPOLIA_MAILBOX), inbox, judge, Addresses.BASE_SEPOLIA_ISM_FROM_GENLAYER);
        vm.stopBroadcast();
        console.log("Escrow", address(escrow));
    }
}
