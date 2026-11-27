// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// The parts of GenLayer's consensus contracts a Solidity contract needs to send a transaction to an
/// intelligent contract. Copied from genlayer-consensus (IConsensusMainWithFees.sol, IFeeManager.sol,
/// IMessages.sol); field order matters.

interface IFeeManager {
    struct FeesDistribution {
        uint256 leaderTimeunitsAllocation;
        uint256 validatorTimeunitsAllocation;
        uint256 appealRounds;
        uint256 executionBudgetPerRound;
        uint256 executionConsumed;
        uint256 totalMessageFees;
        uint256[] rotations;
        uint256 maxPriceGenPerTimeUnit;
        uint256 storageFeeMaxGasPrice;
        uint256 receiptFeeMaxGasPrice;
    }

    function getValidatorsPerRound(uint256 round) external view returns (uint256);

    function calculateRoundFees(FeesDistribution memory feesDistribution, uint256 numOfValidators, uint256 round)
        external
        view
        returns (uint256);
}

interface IMessages {
    enum MessageType {
        External,
        Internal
    }

    /// Gas reserved for one message the intelligent contract sends to an EVM contract.
    struct ExternalMessageFeeParams {
        uint256 gasLimit;
        uint256 maxGasPrice;
    }

    struct MessageFeeAllocationNode {
        MessageType messageType;
        bool onAcceptance;
        uint256 parentIndex;
        address recipient;
        bytes32 callKey;
        uint256 budget;
        bytes feeParams;
    }
}

interface IConsensusMain {
    struct AddTransactionParams {
        address sender;
        address recipient;
        uint256 numOfInitialValidators;
        uint256 maxRotations;
        uint256 validUntil;
        uint256 saltNonce;
        uint256 userValue;
        IFeeManager.FeesDistribution feesDistribution;
        bytes txCalldata;
        IMessages.MessageFeeAllocationNode[] messageAllocations;
    }

    function addTransaction(AddTransactionParams memory params) external payable returns (bytes32 txId);
}
