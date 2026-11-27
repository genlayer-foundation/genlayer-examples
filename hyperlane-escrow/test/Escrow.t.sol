// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {Escrow} from "../src/Escrow.sol";
import {IMailbox, Domains, toBytes32} from "../src/Hyperlane.sol";

/// Records dispatches and charges a configurable fee.
contract MockMailbox is IMailbox {
    uint256 public fee;
    uint32 public lastDestination;
    bytes32 public lastRecipient;
    bytes public lastBody;

    function setFee(uint256 f) external {
        fee = f;
    }

    function dispatch(uint32 d, bytes32 r, bytes calldata b) external payable returns (bytes32) {
        require(msg.value == fee, "fee");
        (lastDestination, lastRecipient, lastBody) = (d, r, b);
        return keccak256(b);
    }

    function quoteDispatch(uint32, bytes32, bytes calldata) external view returns (uint256) {
        return fee;
    }
}

contract RefusesEth {}

contract EscrowTest is Test {
    MockMailbox mailbox = new MockMailbox();
    address inbox = makeAddr("inbox");
    address judge = makeAddr("judge");
    address ism = makeAddr("ism");
    address buyer = makeAddr("buyer");
    address seller = makeAddr("seller");
    Escrow escrow;

    string constant TERMS = "Pay when https://github.com/org/repo/pull/12 is merged";

    function setUp() public {
        escrow = new Escrow(mailbox, inbox, judge, ism);
        vm.deal(buyer, 10 ether);
        vm.deal(seller, 1 ether);
    }

    function _open() internal returns (uint256 id) {
        vm.prank(buyer);
        id = escrow.open{value: 1 ether}(seller, uint64(block.timestamp + 7 days), TERMS);
    }

    function _rule(uint256 id, bool met) internal {
        _rule(id, _round(id), met);
    }

    function _rule(uint256 id, uint32 round, bool met) internal {
        vm.prank(address(mailbox));
        escrow.handle(Domains.GENLAYER_TESTNET, toBytes32(judge), abi.encode(id, round, met, "because"));
    }

    function _state(uint256 id) internal view returns (Escrow.State s) {
        (,,,,,, s,) = escrow.deals(id);
    }

    function _round(uint256 id) internal view returns (uint32 r) {
        (,,,,, r,,) = escrow.deals(id);
    }

    function test_requestSendsIdAndTermsToInbox() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);
        assertEq(mailbox.lastDestination(), Domains.GENLAYER_TESTNET);
        assertEq(mailbox.lastRecipient(), toBytes32(inbox));
        (uint256 sentId, uint32 round, string memory sentTerms) =
            abi.decode(mailbox.lastBody(), (uint256, uint32, string));
        assertEq(sentId, id);
        assertEq(round, 1);
        assertEq(sentTerms, TERMS);
        assertEq(uint8(_state(id)), uint8(Escrow.State.RulingRequested));
    }

    function test_metPaysSeller() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);
        _rule(id, true);
        assertEq(seller.balance, 2 ether);
        assertEq(uint8(_state(id)), uint8(Escrow.State.Released));
    }

    function test_notMetReopens() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);
        _rule(id, false);
        assertEq(uint8(_state(id)), uint8(Escrow.State.Open));
        assertEq(address(escrow).balance, 1 ether);
        vm.prank(seller);
        escrow.requestRuling(id); // can ask again
    }

    function test_oneRequestAtATime() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Escrow.RulingPending.selector, block.timestamp + 1 days));
        escrow.requestRuling(id);
    }

    function test_onlyPartiesRequest() public {
        uint256 id = _open();
        vm.expectRevert(Escrow.NotParty.selector);
        escrow.requestRuling(id);
    }

    function test_exactFee() public {
        mailbox.setFee(5);
        uint256 id = _open();
        vm.prank(seller);
        vm.expectRevert(abi.encodeWithSelector(Escrow.WrongFee.selector, 5));
        escrow.requestRuling{value: 6}(id);
        vm.prank(seller);
        escrow.requestRuling{value: 5}(id);
    }

    function test_rulingOnlyFromJudgeOnGenLayer() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);
        bytes memory body = abi.encode(id, uint32(1), true, "x");

        vm.expectRevert(Escrow.NotMailbox.selector);
        escrow.handle(Domains.GENLAYER_TESTNET, toBytes32(judge), body);

        vm.startPrank(address(mailbox));
        vm.expectRevert(abi.encodeWithSelector(Escrow.NotJudge.selector, Domains.BASE_SEPOLIA, toBytes32(judge)));
        escrow.handle(Domains.BASE_SEPOLIA, toBytes32(judge), body);
        vm.expectRevert(abi.encodeWithSelector(Escrow.NotJudge.selector, Domains.GENLAYER_TESTNET, toBytes32(seller)));
        escrow.handle(Domains.GENLAYER_TESTNET, toBytes32(seller), body);
        vm.stopPrank();
    }

    function test_unrequestedRulingIgnored() public {
        uint256 id = _open();
        _rule(id, true);
        assertEq(uint8(_state(id)), uint8(Escrow.State.Open));
        assertEq(seller.balance, 1 ether);
    }

    function test_reclaimAfterDeadlineThenLateRulingIgnored() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);

        vm.prank(buyer);
        vm.expectRevert(Escrow.DeadlineNotPassed.selector);
        escrow.reclaim(id);

        vm.warp(block.timestamp + 7 days);
        vm.prank(buyer);
        escrow.reclaim(id);
        assertEq(buyer.balance, 10 ether);
        assertEq(_round(id), 1);

        _rule(id, true);
        assertEq(seller.balance, 1 ether);
        assertEq(uint8(_state(id)), uint8(Escrow.State.Refunded));
    }

    function test_unansweredQuestionCanBeAskedAgainAfterTimeout() public {
        uint256 id = _open();
        vm.prank(seller);
        escrow.requestRuling(id);
        vm.warp(block.timestamp + 1 days);
        vm.prank(seller);
        escrow.requestRuling(id);
        assertEq(_round(id), 2);
        (, uint32 round,) = abi.decode(mailbox.lastBody(), (uint256, uint32, string));
        assertEq(round, 2);

        _rule(id, 1, true); // the answer to the first question no longer counts
        assertEq(uint8(_state(id)), uint8(Escrow.State.RulingRequested));
        assertEq(seller.balance, 1 ether);

        _rule(id, 2, true);
        assertEq(seller.balance, 2 ether);
    }

    function test_pendingRulingDelaysReclaim() public {
        uint256 id = _open();
        vm.warp(block.timestamp + 7 days - 1 hours);
        vm.prank(seller);
        escrow.requestRuling(id);
        uint256 asked = block.timestamp;

        vm.warp(block.timestamp + 2 hours); // past the deadline, ruling still on its way
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Escrow.RulingPending.selector, asked + 1 days));
        escrow.reclaim(id);

        _rule(id, true);
        assertEq(seller.balance, 2 ether);
    }

    function test_unansweredRulingStillLetsBuyerReclaim() public {
        uint256 id = _open();
        vm.warp(block.timestamp + 7 days - 1 hours);
        vm.prank(seller);
        escrow.requestRuling(id);
        vm.warp(block.timestamp + 1 days);
        vm.prank(buyer);
        escrow.reclaim(id);
        assertEq(buyer.balance, 10 ether);
    }

    function test_noRequestAfterDeadline() public {
        uint256 id = _open();
        vm.warp(block.timestamp + 7 days);
        vm.prank(seller);
        vm.expectRevert(Escrow.DeadlinePassed.selector);
        escrow.requestRuling(id);
    }

    function test_sellerRefusingEthCanWithdrawLater() public {
        address refuser = address(new RefusesEth());
        vm.prank(buyer);
        uint256 id = escrow.open{value: 1 ether}(refuser, uint64(block.timestamp + 1 days), TERMS);
        vm.prank(buyer);
        escrow.requestRuling(id);
        _rule(id, true); // must not revert
        assertEq(escrow.owed(refuser), 1 ether);
    }

    function test_openChecks() public {
        vm.startPrank(buyer);
        vm.expectRevert(Escrow.NoAmount.selector);
        escrow.open(seller, uint64(block.timestamp + 1), TERMS);
        vm.expectRevert(Escrow.BadSeller.selector);
        escrow.open{value: 1}(buyer, uint64(block.timestamp + 1), TERMS);
        vm.expectRevert(Escrow.DeadlinePassed.selector);
        escrow.open{value: 1}(seller, uint64(block.timestamp), TERMS);
        vm.expectRevert(Escrow.TermsLength.selector);
        escrow.open{value: 1}(seller, uint64(block.timestamp + 1), "");
        vm.stopPrank();
    }
}
