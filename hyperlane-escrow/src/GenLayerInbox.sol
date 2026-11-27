// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IMessageRecipient, Domains, toBytes32} from "./Hyperlane.sol";
import {IConsensusMain, IFeeManager, IMessages} from "./GenLayerConsensus.sol";
import {GenVMCalldata} from "./GenVMCalldata.sol";

/// @title Hyperlane to GenLayer intelligent contract adapter, on GenLayer Chain Testnet
/// @notice Receives Hyperlane messages from Base Sepolia and passes each one to the judge
///         intelligent contract as a GenLayer transaction: `rule(sender, body)`, where `sender` is
///         the contract that sent the message on Base Sepolia. The judge replies to that contract.
///         Pays GenLayer's consensus fee from GEN sent to this contract beforehand, and reserves gas
///         for the judge's one reply (a Mailbox.dispatch run when the transaction is finalized).
///         Only senders the deployer allows are served: each message locks about 0.04 GEN until its
///         transaction is finalized, so an open inbox could be drained by anyone on Base Sepolia.
contract GenLayerInbox is IMessageRecipient {
    address public immutable mailbox;
    IConsensusMain public immutable consensus;
    IFeeManager public immutable feeManager;
    /// Security module that checks messages arriving from Base Sepolia.
    address public immutable interchainSecurityModule;
    address public immutable deployer;
    /// The judge intelligent contract. Set once: it is deployed after this contract, with this address.
    address public judge;
    /// Contracts on Base Sepolia this inbox serves.
    mapping(bytes32 => bool) public allowedSenders;

    /// Budget for running the judge, per round. Unspent fees are refunded to this contract.
    uint256 public immutable executionBudgetPerRound;

    uint256 public constant MAX_BODY_LENGTH = 2048;
    /// Gas reserved for the reply: Mailbox.dispatch, about 150k measured, with room.
    uint256 public constant REPLY_GAS_LIMIT = 500_000;
    /// Highest gas price paid for the reply and for GenLayer receipts (chain gas price is 0.01 gwei).
    uint256 public constant MAX_GAS_PRICE = 20_000_000;
    uint256 public constant REPLY_BUDGET = REPLY_GAS_LIMIT * MAX_GAS_PRICE;
    bytes4 private constant DISPATCH_SELECTOR = bytes4(keccak256("dispatch(uint32,bytes32,bytes)"));

    event Forwarded(bytes32 indexed messageSender, bytes32 indexed genLayerTransaction, uint256 fee);
    event JudgeSet(address judge);
    event SenderAllowed(bytes32 indexed sender, bool allowed);

    error NotMailbox();
    error WrongOrigin(uint32 origin);
    error NoJudge();
    error SenderNotAllowed(bytes32 sender);
    error TransferFailed();
    error BodyTooLong();
    error NotEnoughGen(uint256 required, uint256 balance);
    error NotDeployer();
    error JudgeAlreadySet();

    constructor(
        address mailbox_,
        IConsensusMain consensus_,
        IFeeManager feeManager_,
        address securityModule,
        uint256 executionBudgetPerRound_
    ) {
        mailbox = mailbox_;
        consensus = consensus_;
        feeManager = feeManager_;
        interchainSecurityModule = securityModule;
        executionBudgetPerRound = executionBudgetPerRound_;
        deployer = msg.sender;
    }

    modifier onlyDeployer() {
        if (msg.sender != deployer) revert NotDeployer();
        _;
    }

    function setJudge(address judge_) external onlyDeployer {
        if (judge != address(0)) revert JudgeAlreadySet();
        judge = judge_;
        emit JudgeSet(judge_);
    }

    /// @notice Serve (or stop serving) a contract on Base Sepolia, such as an Escrow.
    function allowSender(address sender, bool allowed) external onlyDeployer {
        allowedSenders[toBytes32(sender)] = allowed;
        emit SenderAllowed(toBytes32(sender), allowed);
    }

    /// @notice Take GEN back out, for example before redeploying.
    function sweep(address payable to, uint256 amount) external onlyDeployer {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// @dev Reverts if this contract holds too little GEN: Hyperlane keeps the message and delivery
    ///      can be retried once it is topped up.
    function handle(uint32 origin, bytes32 sender, bytes calldata body) external payable {
        if (msg.sender != mailbox) revert NotMailbox();
        if (origin != Domains.BASE_SEPOLIA) revert WrongOrigin(origin);
        if (!allowedSenders[sender]) revert SenderNotAllowed(sender);
        if (judge == address(0)) revert NoJudge();
        if (body.length > MAX_BODY_LENGTH) revert BodyTooLong();

        IConsensusMain.AddTransactionParams memory params = transaction(address(uint160(uint256(sender))), body);
        uint256 fee = feeFor(params);
        if (address(this).balance < fee) revert NotEnoughGen(fee, address(this).balance);

        bytes32 txId = consensus.addTransaction{value: fee}(params);
        emit Forwarded(sender, txId, fee);
    }

    /// @notice GEN one forwarded message costs at most; unspent fees come back to this contract.
    function fee() external view returns (uint256) {
        return feeFor(transaction(address(0), ""));
    }

    /// @notice The GenLayer transaction `handle` sends for a message.
    function transaction(address messageSender, bytes memory body)
        public
        view
        returns (IConsensusMain.AddTransactionParams memory params)
    {
        uint256[] memory rotations = new uint256[](1);
        rotations[0] = 3;

        IMessages.MessageFeeAllocationNode[] memory reply = new IMessages.MessageFeeAllocationNode[](1);
        reply[0] = IMessages.MessageFeeAllocationNode({
            messageType: IMessages.MessageType.External,
            onAcceptance: false,
            parentIndex: type(uint256).max,
            recipient: mailbox,
            callKey: bytes32(DISPATCH_SELECTOR),
            budget: REPLY_BUDGET,
            feeParams: abi.encode(IMessages.ExternalMessageFeeParams(REPLY_GAS_LIMIT, MAX_GAS_PRICE))
        });

        params = IConsensusMain.AddTransactionParams({
            sender: address(this),
            recipient: judge,
            numOfInitialValidators: feeManager.getValidatorsPerRound(0),
            maxRotations: 3,
            validUntil: 0,
            saltNonce: 0,
            userValue: 0,
            feesDistribution: IFeeManager.FeesDistribution({
                leaderTimeunitsAllocation: 100,
                validatorTimeunitsAllocation: 200,
                appealRounds: 0,
                executionBudgetPerRound: executionBudgetPerRound,
                executionConsumed: 0,
                totalMessageFees: REPLY_BUDGET,
                rotations: rotations,
                maxPriceGenPerTimeUnit: 2,
                storageFeeMaxGasPrice: 300_000_000,
                receiptFeeMaxGasPrice: MAX_GAS_PRICE
            }),
            txCalldata: GenVMCalldata.transactionData(
                GenVMCalldata.callWithAddressAndBytes("rule", messageSender, body), false
            ),
            messageAllocations: reply
        });
    }

    function feeFor(IConsensusMain.AddTransactionParams memory params) internal view returns (uint256) {
        return feeManager.calculateRoundFees(params.feesDistribution, params.numOfInitialValidators, 0)
            + params.feesDistribution.totalMessageFees;
    }

    /// Top-ups and fee refunds from GenLayer consensus (which sends them with 30,000 gas).
    receive() external payable {}
}
