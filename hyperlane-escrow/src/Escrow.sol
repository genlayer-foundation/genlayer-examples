// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IMailbox, IMessageRecipient, Domains, toBytes32} from "./Hyperlane.sol";

/// @title Escrow released by a GenLayer intelligent contract
/// @notice A buyer locks ETH for a seller with terms written in plain words, for example
///         "Pay when https://github.com/org/repo/pull/12 is merged". Either party asks for a ruling;
///         the question goes over Hyperlane to the EscrowJudge intelligent contract on GenLayer
///         Chain Testnet, which reads the web page, decides, and answers with an external message
///         once its transaction is finalized. A "met" ruling pays the seller; "not met" leaves the
///         escrow open. After the deadline the buyer can take the money back.
///
///         A ruling can fail to arrive (GenLayer validators can't agree, or a message is lost). After
///         RULING_TIMEOUT either party can ask again; each question has a round number, and only the
///         answer to the latest round counts. A pending question also delays the buyer's reclaim
///         until RULING_TIMEOUT after it was asked, so an answer near the deadline still has time.
contract Escrow is IMessageRecipient {
    enum State {
        None,
        Open,
        RulingRequested,
        Released,
        Refunded
    }

    struct Deal {
        address buyer;
        address seller;
        uint256 amount;
        uint64 deadline;
        uint64 requestedAt;
        uint32 round;
        State state;
        string terms;
    }

    /// Longest terms accepted, in bytes. The judge reads them; long text costs more on GenLayer.
    uint256 public constant MAX_TERMS_LENGTH = 1000;
    /// How long a question may stay unanswered before it can be asked again.
    uint256 public constant RULING_TIMEOUT = 1 days;

    IMailbox public immutable mailbox;
    /// GenLayerInbox on GenLayer Chain Testnet: where questions go.
    bytes32 public immutable inbox;
    /// EscrowJudge's address on GenLayer Chain Testnet: the only sender rulings are accepted from.
    bytes32 public immutable judge;
    /// Security module that checks messages arriving from GenLayer Chain Testnet.
    address public immutable interchainSecurityModule;

    uint256 public dealCount;
    mapping(uint256 => Deal) public deals;
    /// Payments that could not be sent directly (the seller is a contract that refuses ETH).
    mapping(address => uint256) public owed;

    event Opened(uint256 indexed id, address indexed buyer, address indexed seller, uint256 amount, uint64 deadline, string terms);
    event RulingRequested(uint256 indexed id, uint32 round, address indexed by, bytes32 messageId);
    event Released(uint256 indexed id, address indexed seller, uint256 amount, string reason);
    event NotMet(uint256 indexed id, string reason);
    event Refunded(uint256 indexed id, address indexed buyer, uint256 amount);
    event StaleRulingIgnored(uint256 indexed id, uint32 round, bool met, string reason);

    error NoAmount();
    error BadSeller();
    error DeadlinePassed();
    error DeadlineNotPassed();
    error RulingPending(uint256 until);
    error TermsLength();
    error NotParty();
    error WrongState(State state);
    error WrongFee(uint256 required);
    error NotMailbox();
    error NotJudge(uint32 origin, bytes32 sender);
    error NothingOwed();
    error TransferFailed();

    constructor(IMailbox mailbox_, address inbox_, address judge_, address securityModule) {
        mailbox = mailbox_;
        inbox = toBytes32(inbox_);
        judge = toBytes32(judge_);
        interchainSecurityModule = securityModule;
    }

    /// @notice Lock the ETH sent for `seller` until the terms are met or the deadline passes.
    function open(address seller, uint64 deadline, string calldata terms) external payable returns (uint256 id) {
        if (msg.value == 0) revert NoAmount();
        if (seller == address(0) || seller == msg.sender) revert BadSeller();
        if (deadline <= block.timestamp) revert DeadlinePassed();
        if (bytes(terms).length == 0 || bytes(terms).length > MAX_TERMS_LENGTH) revert TermsLength();

        id = ++dealCount;
        deals[id] = Deal(msg.sender, seller, msg.value, deadline, 0, 0, State.Open, terms);
        emit Opened(id, msg.sender, seller, msg.value, deadline, terms);
    }

    /// @notice The message the next `requestRuling` sends, and the fee Hyperlane charges for it
    ///         (pass it as value): abi.encode(uint256 id, uint32 round, string terms).
    function rulingRequest(uint256 id) public view returns (bytes memory body, uint256 fee) {
        Deal storage deal = deals[id];
        body = abi.encode(id, deal.round + 1, deal.terms);
        fee = mailbox.quoteDispatch(Domains.GENLAYER_TESTNET, inbox, body);
    }

    /// @notice Ask the judge whether the terms are met. One question at a time per deal, unless the
    ///         last one went unanswered for RULING_TIMEOUT.
    function requestRuling(uint256 id) external payable returns (bytes32 messageId) {
        Deal storage deal = deals[id];
        if (msg.sender != deal.buyer && msg.sender != deal.seller) revert NotParty();
        if (deal.state == State.RulingRequested) {
            uint256 until = deal.requestedAt + RULING_TIMEOUT;
            if (block.timestamp < until) revert RulingPending(until);
        } else if (deal.state != State.Open) {
            revert WrongState(deal.state);
        }
        if (block.timestamp >= deal.deadline) revert DeadlinePassed();

        (bytes memory body, uint256 fee) = rulingRequest(id);
        // Exact fee: Hyperlane would refund any excess to this contract, which accepts no ETH.
        if (msg.value != fee) revert WrongFee(fee);

        deal.state = State.RulingRequested;
        deal.requestedAt = uint64(block.timestamp);
        deal.round += 1;
        messageId = mailbox.dispatch{value: fee}(Domains.GENLAYER_TESTNET, inbox, body);
        emit RulingRequested(id, deal.round, msg.sender, messageId);
    }

    /// @notice Hyperlane delivers the judge's ruling here:
    ///         abi.encode(uint256 id, uint32 round, bool met, string reason).
    /// @dev Never reverts on a valid ruling, so a delivered message can't get stuck.
    function handle(uint32 origin, bytes32 sender, bytes calldata body) external payable {
        if (msg.sender != address(mailbox)) revert NotMailbox();
        if (origin != Domains.GENLAYER_TESTNET || sender != judge) revert NotJudge(origin, sender);

        (uint256 id, uint32 round, bool met, string memory reason) = abi.decode(body, (uint256, uint32, bool, string));
        Deal storage deal = deals[id];
        if (deal.state != State.RulingRequested || round != deal.round) {
            // An answer to an earlier question, or one that arrived after the buyer reclaimed.
            emit StaleRulingIgnored(id, round, met, reason);
            return;
        }

        if (!met) {
            deal.state = State.Open;
            emit NotMet(id, reason);
            return;
        }

        deal.state = State.Released;
        _pay(deal.seller, deal.amount);
        emit Released(id, deal.seller, deal.amount, reason);
    }

    /// @notice After the deadline the buyer takes back an escrow that was not released.
    function reclaim(uint256 id) external {
        Deal storage deal = deals[id];
        if (msg.sender != deal.buyer) revert NotParty();
        if (deal.state != State.Open && deal.state != State.RulingRequested) revert WrongState(deal.state);
        if (block.timestamp < deal.deadline) revert DeadlineNotPassed();
        if (deal.state == State.RulingRequested) {
            uint256 until = deal.requestedAt + RULING_TIMEOUT;
            if (block.timestamp < until) revert RulingPending(until);
        }

        deal.state = State.Refunded;
        _pay(deal.buyer, deal.amount);
        emit Refunded(id, deal.buyer, deal.amount);
    }

    /// @notice Collect a payment that could not be sent directly.
    function withdraw() external {
        uint256 amount = owed[msg.sender];
        if (amount == 0) revert NothingOwed();
        owed[msg.sender] = 0;
        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// Sends ETH with bounded gas; if the recipient refuses it, it stays claimable with `withdraw`.
    function _pay(address to, uint256 amount) private {
        (bool ok,) = to.call{value: amount, gas: 30_000}("");
        if (!ok) owed[to] += amount;
    }
}
