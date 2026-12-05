// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {AbstractReactive} from "@reactive/src/base/AbstractReactive.sol";
import {XfersCallback} from "./XfersCallback.sol";

contract XfersMonitor is AbstractReactive {
    // Ethereum Sepolia
    uint256 public constant ORIGIN_CHAIN_ID = 11155111;
    uint64 public constant CALLBACK_GAS_LIMIT = 3_000_000;
    uint256 private constant TRANSFER_TOPIC_0 = uint256(keccak256("Transfer(address,address,uint256)"));

    address public immutable OWNER;
    address public immutable TOKEN;
    uint256 public immutable DESTINATION_CHAIN_ID;
    address public CALLBACK_ADDR;
    address public trackedWallet;

    uint256 public remaining;
    uint256 public lastTxHash;
    uint256 public lastReactBlockNumber;
    uint256 public totalVolume;
    uint256 public maxTransferAmount;
    uint256 public maxTotalVolume;
    mapping(bytes32 => bool) private requestedWalletTransfers;

    event Turnover(address indexed token, uint256 indexed volume);
    event CallbackRequested(
        uint256 indexed destinationChainId, address indexed callbackAddress, uint256 amount, uint256 sourceTxHash
    );

    constructor(address token, uint256 destinationChainId, uint256 limit) payable {
        require(token != address(0), "Zero token");
        require(limit > 0, "Zero limit");

        OWNER = msg.sender;
        TOKEN = token;
        DESTINATION_CHAIN_ID = destinationChainId;
        remaining = limit;
        setSubscriptions(true);
    }

    function setCallback(address callback) external {
        require(msg.sender == OWNER, "Not owner");
        require(callback != address(0), "Zero callback");
        CALLBACK_ADDR = callback;
    }

    /// @notice Activate wallet accounting with separate filters for the sender and recipient.
    /// @dev Configure this before the legacy callback is activated. The wallet stays fixed for this monitor.
    function setWalletCallback(address callback, address wallet) external {
        require(msg.sender == OWNER, "Not owner");
        require(CALLBACK_ADDR == address(0), "Callback already configured");
        require(callback != address(0), "Zero callback");
        require(wallet != address(0), "Zero wallet");

        bool active = remaining != 0;
        if (active) setSubscriptions(false);
        trackedWallet = wallet;
        CALLBACK_ADDR = callback;
        if (active) setSubscriptions(true);
    }

    /// @notice Zero disables the corresponding amount cap.
    function setVolumeLimits(uint256 singleLimit, uint256 totalLimit) external {
        require(msg.sender == OWNER, "Not owner");
        require(totalLimit == 0 || totalLimit >= totalVolume, "Below used volume");
        maxTransferAmount = singleLimit;
        maxTotalVolume = totalLimit;
        if (totalLimit != 0 && totalVolume == totalLimit && remaining != 0) {
            remaining = 0;
            setSubscriptions(false);
        }
    }

    function updateLimit(uint256 limit) external payable {
        require(msg.sender == OWNER, "Not owner");
        require(limit == 0 || maxTotalVolume == 0 || totalVolume < maxTotalVolume, "Volume limit reached");
        bool wasActive = remaining != 0;
        remaining = limit;

        if (limit == 0) {
            if (wasActive) setSubscriptions(false);
        } else {
            _coverDebt();
            if (!wasActive) setSubscriptions(true);
        }
    }

    function react(LogRecord calldata log) external override onlySystem {
        if (remaining == 0 || CALLBACK_ADDR == address(0)) return;
        if (log.chainId != ORIGIN_CHAIN_ID || log.contractAddress != TOKEN || log.topic0 != TRANSFER_TOPIC_0) return;
        if (log.opCode != 3 || log.data.length != 32) return;

        uint256 amount = abi.decode(log.data, (uint256));
        if (maxTransferAmount != 0 && amount > maxTransferAmount) return;
        if (maxTotalVolume != 0 && amount > maxTotalVolume - totalVolume) return;
        bytes memory payload;
        if (trackedWallet == address(0)) {
            payload = abi.encodeCall(XfersCallback.onTransfer, (address(0), TOKEN, amount, log.txHash));
        } else {
            payload = walletCallbackPayload(log, amount);
            if (payload.length == 0) return;
        }

        lastTxHash = log.txHash;
        lastReactBlockNumber = block.number;
        totalVolume += amount;
        remaining -= 1;
        if (maxTotalVolume != 0 && totalVolume == maxTotalVolume) remaining = 0;
        emit Turnover(TOKEN, amount);
        emit CallbackRequested(DESTINATION_CHAIN_ID, CALLBACK_ADDR, amount, log.txHash);

        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DESTINATION_CHAIN_ID, recipient: CALLBACK_ADDR, gasLimit: CALLBACK_GAS_LIMIT, payload: payload
            })
        );
        if (remaining == 0) setSubscriptions(false);
    }

    function walletCallbackPayload(LogRecord calldata log, uint256 amount) private returns (bytes memory) {
        if (log.topic1 > type(uint160).max || log.topic2 > type(uint160).max) return "";
        address from = address(uint160(log.topic1));
        address to = address(uint160(log.topic2));
        // Ignore unrelated logs and self-transfers, which have no wallet inflow or outflow.
        if ((from == trackedWallet) == (to == trackedWallet)) return "";

        bytes32 eventId = keccak256(abi.encode(log.chainId, log.txHash, log.logIndex));
        if (requestedWalletTransfers[eventId]) return "";
        requestedWalletTransfers[eventId] = true;

        XfersCallback.WalletTransfer memory transfer = XfersCallback.WalletTransfer({
            sourceChainId: log.chainId,
            token: TOKEN,
            wallet: trackedWallet,
            from: from,
            to: to,
            amount: amount,
            sourceBlockNumber: log.blockNumber,
            sourceTxHash: log.txHash,
            sourceLogIndex: log.logIndex
        });
        // Reactive Omni replaces the first address argument with this monitor's address.
        return abi.encodeCall(XfersCallback.onWalletTransfer, (address(0), transfer));
    }

    function setSubscriptions(bool subscribe) private {
        if (trackedWallet == address(0)) {
            setTransferFilter(subscribe, REACTIVE_IGNORE, REACTIVE_IGNORE);
        } else {
            uint256 walletTopic = uint256(uint160(trackedWallet));
            setTransferFilter(subscribe, walletTopic, REACTIVE_IGNORE);
            setTransferFilter(subscribe, REACTIVE_IGNORE, walletTopic);
        }
    }

    function setTransferFilter(bool subscribe, uint256 fromTopic, uint256 toTopic) private {
        if (subscribe) {
            SYSTEM.subscribe(ORIGIN_CHAIN_ID, TOKEN, TRANSFER_TOPIC_0, fromTopic, toTopic, REACTIVE_IGNORE);
        } else {
            SYSTEM.unsubscribe(ORIGIN_CHAIN_ID, TOKEN, TRANSFER_TOPIC_0, fromTopic, toTopic, REACTIVE_IGNORE);
        }
    }
}
