// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {GenLayerInbox} from "../src/GenLayerInbox.sol";
import {IConsensusMain, IFeeManager, IMessages} from "../src/GenLayerConsensus.sol";
import {GenVMCalldata} from "../src/GenVMCalldata.sol";
import {Domains, toBytes32} from "../src/Hyperlane.sol";

contract MockFeeManager {
    function getValidatorsPerRound(uint256) external pure returns (uint256) {
        return 5;
    }

    function calculateRoundFees(IFeeManager.FeesDistribution memory d, uint256, uint256)
        external
        pure
        returns (uint256)
    {
        return d.executionBudgetPerRound * (d.rotations[0] + 1);
    }
}

contract MockConsensus {
    IConsensusMain.AddTransactionParams internal last;
    uint256 public lastValue;
    IMessages.MessageFeeAllocationNode public lastAllocation;

    function addTransaction(IConsensusMain.AddTransactionParams memory p) external payable returns (bytes32) {
        lastValue = msg.value;
        last.sender = p.sender;
        last.recipient = p.recipient;
        last.numOfInitialValidators = p.numOfInitialValidators;
        last.txCalldata = p.txCalldata;
        last.feesDistribution.totalMessageFees = p.feesDistribution.totalMessageFees;
        require(p.messageAllocations.length == 1, "one allocation");
        lastAllocation = p.messageAllocations[0];
        return keccak256("tx");
    }

    function lastParams() external view returns (address, address, uint256, bytes memory, uint256) {
        return (last.sender, last.recipient, last.numOfInitialValidators, last.txCalldata, last.feesDistribution.totalMessageFees);
    }
}

/// The live consensus contracts need Arbitrum precompiles that anvil lacks; script/simulate-inbox.sh
/// runs the same call against the real chain with eth_call.
contract GenLayerInboxTest is Test {
    address mailbox = makeAddr("mailbox");
    address judge = makeAddr("judge");
    address escrow = makeAddr("escrow on Base Sepolia");
    MockConsensus consensus = new MockConsensus();
    GenLayerInbox inbox;

    function setUp() public {
        inbox = new GenLayerInbox(
            mailbox, IConsensusMain(address(consensus)), IFeeManager(address(new MockFeeManager())), address(0x15a), 1e16
        );
        inbox.setJudge(judge);
        inbox.allowSender(escrow, true);
    }

    function test_forwardsMessageToJudge() public {
        bytes memory body = abi.encode(uint256(1), "terms");
        uint256 fee = inbox.fee();
        assertEq(fee, 4e16 + inbox.REPLY_BUDGET());
        vm.deal(address(inbox), 1 ether);

        vm.prank(mailbox);
        inbox.handle(Domains.BASE_SEPOLIA, toBytes32(escrow), body);

        (address sender, address recipient, uint256 validators, bytes memory txCalldata, uint256 messageFees) =
            consensus.lastParams();
        assertEq(sender, address(inbox));
        assertEq(recipient, judge);
        assertEq(validators, 5);
        assertEq(txCalldata, GenVMCalldata.transactionData(GenVMCalldata.callWithAddressAndBytes("rule", escrow, body), false));
        assertEq(messageFees, inbox.REPLY_BUDGET());
        assertEq(consensus.lastValue(), fee);
        assertEq(address(inbox).balance, 1 ether - fee);

        (IMessages.MessageType kind, bool onAcceptance, uint256 parent, address to, bytes32 callKey, uint256 budget, bytes memory feeParams) =
            consensus.lastAllocation();
        assertEq(uint8(kind), uint8(IMessages.MessageType.External));
        assertFalse(onAcceptance);
        assertEq(parent, type(uint256).max);
        assertEq(to, mailbox);
        assertEq(callKey, bytes32(bytes4(0xfa31de01)));
        assertEq(budget, 500_000 * 20_000_000);
        assertEq(feeParams, abi.encode(uint256(500_000), uint256(20_000_000)));
    }

    function test_revertsWhenOutOfGen() public {
        vm.prank(mailbox);
        vm.expectPartialRevert(GenLayerInbox.NotEnoughGen.selector);
        inbox.handle(Domains.BASE_SEPOLIA, toBytes32(escrow), "");
    }

    function test_onlyMailboxFromBaseSepolia() public {
        vm.expectRevert(GenLayerInbox.NotMailbox.selector);
        inbox.handle(Domains.BASE_SEPOLIA, toBytes32(escrow), "");
        vm.prank(mailbox);
        vm.expectRevert(abi.encodeWithSelector(GenLayerInbox.WrongOrigin.selector, uint32(8453)));
        inbox.handle(8453, toBytes32(escrow), "");
    }

    function test_onlyAllowedSenders() public {
        vm.deal(address(inbox), 1 ether);
        address stranger = makeAddr("stranger");
        vm.prank(mailbox);
        vm.expectRevert(abi.encodeWithSelector(GenLayerInbox.SenderNotAllowed.selector, toBytes32(stranger)));
        inbox.handle(Domains.BASE_SEPOLIA, toBytes32(stranger), "");

        inbox.allowSender(escrow, false);
        vm.prank(mailbox);
        vm.expectRevert(abi.encodeWithSelector(GenLayerInbox.SenderNotAllowed.selector, toBytes32(escrow)));
        inbox.handle(Domains.BASE_SEPOLIA, toBytes32(escrow), "");

        vm.prank(stranger);
        vm.expectRevert(GenLayerInbox.NotDeployer.selector);
        inbox.allowSender(stranger, true);
    }

    function test_sweep() public {
        vm.deal(address(inbox), 1 ether);
        address payable to = payable(makeAddr("treasury"));
        vm.prank(escrow);
        vm.expectRevert(GenLayerInbox.NotDeployer.selector);
        inbox.sweep(to, 1 ether);
        inbox.sweep(to, 1 ether);
        assertEq(to.balance, 1 ether);
    }

    function test_bodyLimit() public {
        vm.deal(address(inbox), 1 ether);
        vm.prank(mailbox);
        vm.expectRevert(GenLayerInbox.BodyTooLong.selector);
        inbox.handle(Domains.BASE_SEPOLIA, toBytes32(escrow), new bytes(2049));
    }

    function test_judgeSetOnceByDeployer() public {
        vm.expectRevert(GenLayerInbox.JudgeAlreadySet.selector);
        inbox.setJudge(address(1));
        vm.prank(escrow);
        vm.expectRevert(GenLayerInbox.NotDeployer.selector);
        inbox.setJudge(address(1));
    }

    function test_noJudgeYet() public {
        GenLayerInbox fresh = new GenLayerInbox(mailbox, IConsensusMain(address(consensus)), IFeeManager(address(0)), address(0), 1);
        fresh.allowSender(escrow, true);
        vm.prank(mailbox);
        vm.expectRevert(GenLayerInbox.NoJudge.selector);
        fresh.handle(Domains.BASE_SEPOLIA, toBytes32(escrow), "");
    }

    function test_acceptsRefundsWithLittleGas() public {
        vm.deal(address(this), 1);
        (bool ok,) = address(inbox).call{value: 1, gas: 30_000}("");
        assertTrue(ok);
    }
}
