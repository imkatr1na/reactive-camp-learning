// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {AbstractCallback} from "@reactive/src/base/AbstractCallback.sol";

contract XfersCallback is AbstractCallback {
    struct WalletTransfer {
        uint256 sourceChainId;
        address token;
        address wallet;
        address from;
        address to;
        uint256 amount;
        uint256 sourceBlockNumber;
        uint256 sourceTxHash;
        uint256 sourceLogIndex;
    }

    error InvalidWalletTransfer();

    WalletTransfer[] private walletTransfers;
    mapping(bytes32 => bool) public walletTransferRecorded;
    mapping(address => mapping(address => uint256)) public totalIncoming;
    mapping(address => mapping(address => uint256)) public totalOutgoing;

    event WalletTransferRecorded(bytes32 indexed eventId, address indexed wallet, address indexed token, bool incoming);
    uint256 public callbackCount;
    uint256 public totalVolume;
    address public lastToken;
    uint256 public lastSourceTxHash;

    event TransferCallbackReceived(
        address indexed reactive_, address indexed token_, uint256 amount_, uint256 sourceTxHash_
    );

    constructor(IPayable callbackProxy_, address callbackSender_)
        payable
        AbstractCallback(callbackProxy_, callbackSender_)
    {}

    function onTransfer(address reactive_, address token_, uint256 amount_, uint256 sourceTxHash_)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive_)
    {
        require(token_ != address(0), "Zero token");

        recordTotals(reactive_, token_, amount_, sourceTxHash_);
    }

    function onWalletTransfer(address reactive, WalletTransfer calldata transfer)
        external
        onlyServiceProvider
        onlyCallbackSender(reactive)
    {
        bool incoming = transfer.to == transfer.wallet;
        bool outgoing = transfer.from == transfer.wallet;
        if (transfer.wallet == address(0) || transfer.token == address(0) || incoming == outgoing) {
            revert InvalidWalletTransfer();
        }

        bytes32 eventId = keccak256(abi.encode(transfer.sourceChainId, transfer.sourceTxHash, transfer.sourceLogIndex));
        if (walletTransferRecorded[eventId]) return;

        walletTransferRecorded[eventId] = true;
        walletTransfers.push(transfer);
        if (incoming) {
            totalIncoming[transfer.wallet][transfer.token] += transfer.amount;
        } else {
            totalOutgoing[transfer.wallet][transfer.token] += transfer.amount;
        }
        recordTotals(reactive, transfer.token, transfer.amount, transfer.sourceTxHash);
        emit WalletTransferRecorded(eventId, transfer.wallet, transfer.token, incoming);
    }

    function walletTransferCount() external view returns (uint256) {
        return walletTransfers.length;
    }

    function walletTransferAt(uint256 index) external view returns (WalletTransfer memory) {
        return walletTransfers[index];
    }

    function recordTotals(address reactive, address token, uint256 amount, uint256 sourceTxHash) private {
        callbackCount += 1;
        totalVolume += amount;
        lastToken = token;
        lastSourceTxHash = sourceTxHash;

        emit TransferCallbackReceived(reactive, token, amount, sourceTxHash);
    }
}
