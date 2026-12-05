// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {CampTestToken} from "../src/CampTestToken.sol";
import {XfersCallback} from "../src/XfersCallback.sol";
import {XfersMonitor} from "../src/XfersMonitor.sol";
import {XfersMockSystem, XfersMockProxy} from "./Xfers.t.sol";

contract ChainMonthTest is Test {
    uint256 private constant SEPOLIA = 11155111;
    address private constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 private constant TRANSFER_TOPIC = uint256(keccak256("Transfer(address,address,uint256)"));
    uint256 private constant IGNORE_TOPIC = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;
    uint256 private constant LIMIT = 3;
    address private constant WALLET = address(0x1234);
    address private constant COUNTERPARTY = address(0x5678);

    XfersMockSystem private system;
    XfersMockProxy private proxy;
    CampTestToken private token;
    XfersMonitor private monitor;
    XfersCallback private callback;

    function setUp() public {
        vm.etch(SYSTEM, address(new XfersMockSystem()).code);
        system = XfersMockSystem(payable(SYSTEM));
        proxy = new XfersMockProxy();
        token = new CampTestToken(1_000_000 ether);
        monitor = new XfersMonitor(address(token), SEPOLIA, LIMIT);
        callback = new XfersCallback(IPayable(payable(address(proxy))), address(monitor));
        monitor.setWalletCallback(address(callback), WALLET);
    }

    function test_recordsTwoTransferLogsFromTheSameTransaction() public {
        vm.recordLogs();
        token.transfer(WALLET, 25 ether);
        vm.prank(WALLET);
        token.transfer(COUNTERPARTY, 9 ether);
        Vm.Log[] memory transfers = vm.getRecordedLogs();
        assertEq(transfers.length, 2);

        for (uint256 index = 0; index < transfers.length; ++index) {
            Vm.Log memory transfer = transfers[index];
            IReactive.LogRecord memory log = transferLog(address(0), address(0), index);
            log.contractAddress = transfer.emitter;
            log.topic0 = uint256(transfer.topics[0]);
            log.topic1 = uint256(transfer.topics[1]);
            log.topic2 = uint256(transfer.topics[2]);
            log.data = transfer.data;
            react(log);
            assertTrue(deliverLastRequest(address(monitor)));
        }

        assertEq(callback.walletTransferCount(), 2);
        assertEq(callback.callbackCount(), 2);
        assertEq(callback.totalIncoming(WALLET, address(token)), 25 ether);
        assertEq(callback.totalOutgoing(WALLET, address(token)), 9 ether);
        assertEq(callback.totalVolume(), 34 ether);

        XfersCallback.WalletTransfer memory incoming = callback.walletTransferAt(0);
        assertEq(incoming.sourceChainId, SEPOLIA);
        assertEq(incoming.token, address(token));
        assertEq(incoming.wallet, WALLET);
        assertEq(incoming.from, address(this));
        assertEq(incoming.to, WALLET);
        assertEq(incoming.amount, 25 ether);
        assertEq(incoming.sourceBlockNumber, 100);
        assertEq(incoming.sourceTxHash, 0xABC);
        assertEq(incoming.sourceLogIndex, 0);

        XfersCallback.WalletTransfer memory outgoing = callback.walletTransferAt(1);
        assertEq(outgoing.from, WALLET);
        assertEq(outgoing.to, COUNTERPARTY);
        assertEq(outgoing.amount, 9 ether);
        assertEq(outgoing.sourceTxHash, incoming.sourceTxHash);
        assertEq(outgoing.sourceLogIndex, 1);
    }

    function test_sourceAndCallbackReplaysDoNotConsumeLimitOrDoubleCount() public {
        IReactive.LogRecord memory log = transferLog(COUNTERPARTY, WALLET, 4);
        react(log);
        react(log);
        assertEq(system.requestCount(), 1);
        assertEq(monitor.remaining(), LIMIT - 1);
        assertEq(monitor.totalVolume(), 5 ether);

        assertTrue(deliverLastRequest(address(monitor)));
        assertTrue(deliverLastRequest(address(monitor)));
        assertTrue(callback.walletTransferRecorded(keccak256(abi.encode(SEPOLIA, log.txHash, log.logIndex))));
        assertEq(callback.walletTransferCount(), 1);
        assertEq(callback.callbackCount(), 1);
        assertEq(callback.totalIncoming(WALLET, address(token)), 5 ether);
        assertEq(callback.totalOutgoing(WALLET, address(token)), 0);
        assertEq(callback.totalVolume(), 5 ether);
    }

    function test_failedCallbackRequestCanBeRetriedWithoutLosingTheEvent() public {
        IReactive.LogRecord memory log = transferLog(COUNTERPARTY, WALLET, 0);
        bytes memory failure = abi.encodeWithSignature("Error(string)", "Callback unavailable");
        vm.mockCallRevert(SYSTEM, abi.encodeWithSelector(ISystemContract.requestCallbackV_1_0.selector), failure);
        vm.expectRevert(failure);
        react(log);
        assertEq(monitor.remaining(), LIMIT);
        assertEq(monitor.totalVolume(), 0);

        vm.clearMockedCalls();
        react(log);
        assertEq(system.requestCount(), 1);
        assertTrue(deliverLastRequest(address(monitor)));
        assertEq(callback.walletTransferCount(), 1);
    }

    function test_ignoresUnrelatedSelfAndMalformedLogs() public {
        react(transferLog(COUNTERPARTY, address(this), 0));
        react(transferLog(WALLET, WALLET, 1));

        IReactive.LogRecord memory log = transferLog(COUNTERPARTY, WALLET, 2);
        log.chainId = SEPOLIA + 1;
        react(log);
        log.chainId = SEPOLIA;
        log.contractAddress = address(this);
        react(log);
        log.contractAddress = address(token);
        log.opCode = 4;
        react(log);
        log.opCode = 3;
        log.topic1 = uint256(1) << 160;
        react(log);
        log.topic1 = uint256(uint160(COUNTERPARTY));
        log.data = hex"01";
        react(log);
        assertEq(system.requestCount(), 0);
        assertEq(monitor.remaining(), LIMIT);
    }

    function test_rejectsDirectCallsAndWrongReactiveSender() public {
        IReactive.LogRecord memory log = transferLog(COUNTERPARTY, WALLET, 0);
        vm.prank(COUNTERPARTY);
        vm.expectRevert();
        monitor.react(log);

        react(log);
        XfersCallback.WalletTransfer memory transfer = XfersCallback.WalletTransfer({
            sourceChainId: log.chainId,
            token: log.contractAddress,
            wallet: WALLET,
            from: COUNTERPARTY,
            to: WALLET,
            amount: 5 ether,
            sourceBlockNumber: log.blockNumber,
            sourceTxHash: log.txHash,
            sourceLogIndex: log.logIndex
        });
        vm.prank(COUNTERPARTY);
        vm.expectRevert();
        callback.onWalletTransfer(address(monitor), transfer);
        assertFalse(deliverLastRequest(COUNTERPARTY));
        assertEq(callback.walletTransferCount(), 0);
        assertTrue(deliverLastRequest(address(monitor)));
    }

    function test_rejectsAuthenticatedCallbackForAnUnrelatedTransfer() public {
        XfersCallback.WalletTransfer memory transfer;
        transfer.sourceChainId = SEPOLIA;
        transfer.token = address(token);
        transfer.wallet = WALLET;
        transfer.from = COUNTERPARTY;
        transfer.to = address(this);
        bytes memory payload = abi.encodeCall(XfersCallback.onWalletTransfer, (address(0), transfer));
        assertFalse(proxy.deliver(address(callback), address(monitor), payload));
        assertEq(callback.walletTransferCount(), 0);
        assertEq(callback.totalVolume(), 0);
    }

    function test_subscriptionFiltersPauseAndResumeAtTheLimit() public {
        assertEq(system.unsubscribeCount(), 1);
        monitor.updateLimit(1);
        uint256 walletTopic = uint256(uint160(WALLET));
        vm.expectCall(
            SYSTEM,
            abi.encodeCall(
                XfersMockSystem.unsubscribe,
                (SEPOLIA, address(token), TRANSFER_TOPIC, walletTopic, IGNORE_TOPIC, IGNORE_TOPIC)
            )
        );
        vm.expectCall(
            SYSTEM,
            abi.encodeCall(
                XfersMockSystem.unsubscribe,
                (SEPOLIA, address(token), TRANSFER_TOPIC, IGNORE_TOPIC, walletTopic, IGNORE_TOPIC)
            )
        );
        react(transferLog(COUNTERPARTY, WALLET, 0));
        react(transferLog(WALLET, COUNTERPARTY, 1));
        assertEq(system.requestCount(), 1);
        assertEq(system.unsubscribeCount(), 3);
        assertEq(monitor.remaining(), 0);

        vm.expectCall(
            SYSTEM,
            abi.encodeCall(
                XfersMockSystem.subscribe,
                (SEPOLIA, address(token), TRANSFER_TOPIC, walletTopic, IGNORE_TOPIC, IGNORE_TOPIC)
            )
        );
        vm.expectCall(
            SYSTEM,
            abi.encodeCall(
                XfersMockSystem.subscribe,
                (SEPOLIA, address(token), TRANSFER_TOPIC, IGNORE_TOPIC, walletTopic, IGNORE_TOPIC)
            )
        );
        monitor.updateLimit(2);
        react(transferLog(COUNTERPARTY, WALLET, 0));
        react(transferLog(WALLET, COUNTERPARTY, 1));
        assertEq(system.requestCount(), 2);
        assertEq(monitor.remaining(), 1);
    }

    function test_onlyOwnerCanConfigureWalletAndOnlyOnce() public {
        XfersMonitor unconfigured = new XfersMonitor(address(token), SEPOLIA, LIMIT);
        vm.prank(COUNTERPARTY);
        vm.expectRevert(bytes("Not owner"));
        unconfigured.setWalletCallback(address(callback), WALLET);
        vm.expectRevert(bytes("Zero wallet"));
        unconfigured.setWalletCallback(address(callback), address(0));
        vm.expectRevert(bytes("Callback already configured"));
        monitor.setWalletCallback(address(callback), COUNTERPARTY);
        assertEq(monitor.trackedWallet(), WALLET);
    }

    function test_singleAmountCapAllowsBoundaryAndBlocksOversize() public {
        monitor.setVolumeLimits(5 ether, 10 ether);
        IReactive.LogRecord memory log = transferLog(COUNTERPARTY, WALLET, 0);
        log.data = abi.encode(6 ether);
        react(log);
        assertEq(system.requestCount(), 0);
        assertEq(monitor.remaining(), LIMIT);
        assertEq(monitor.totalVolume(), 0);

        react(transferLog(COUNTERPARTY, WALLET, 1));
        assertTrue(deliverLastRequest(address(monitor)));
        assertEq(callback.walletTransferCount(), 1);
        assertEq(monitor.totalVolume(), 5 ether);
    }

    function test_totalCapBlocksOvershootPausesAndResumes() public {
        monitor.setVolumeLimits(0, 8 ether);
        react(transferLog(COUNTERPARTY, WALLET, 0));
        assertTrue(deliverLastRequest(address(monitor)));

        IReactive.LogRecord memory log = transferLog(WALLET, COUNTERPARTY, 1);
        log.data = abi.encode(4 ether);
        react(log);
        assertEq(system.requestCount(), 1);
        assertEq(monitor.totalVolume(), 5 ether);
        assertEq(monitor.remaining(), LIMIT - 1);

        log.data = abi.encode(3 ether);
        react(log);
        assertTrue(deliverLastRequest(address(monitor)));
        assertEq(monitor.totalVolume(), 8 ether);
        assertEq(monitor.remaining(), 0);
        assertEq(system.unsubscribeCount(), 3);

        react(transferLog(COUNTERPARTY, WALLET, 2));
        assertEq(system.requestCount(), 2);
        vm.expectRevert(bytes("Volume limit reached"));
        monitor.updateLimit(1);

        monitor.setVolumeLimits(0, 13 ether);
        monitor.updateLimit(1);
        react(transferLog(COUNTERPARTY, WALLET, 2));
        assertTrue(deliverLastRequest(address(monitor)));
        assertEq(callback.walletTransferCount(), 3);
        assertEq(monitor.totalVolume(), 13 ether);
        assertEq(monitor.remaining(), 0);
    }

    function test_onlyOwnerSetsCapsAndCannotSetBelowUsedVolume() public {
        vm.prank(COUNTERPARTY);
        vm.expectRevert(bytes("Not owner"));
        monitor.setVolumeLimits(1 ether, 2 ether);

        react(transferLog(COUNTERPARTY, WALLET, 0));
        vm.expectRevert(bytes("Below used volume"));
        monitor.setVolumeLimits(1 ether, 4 ether);
        assertEq(monitor.maxTransferAmount(), 0);
        assertEq(monitor.maxTotalVolume(), 0);

        monitor.setVolumeLimits(5 ether, 5 ether);
        assertEq(monitor.remaining(), 0);
        assertEq(system.unsubscribeCount(), 3);
    }

    function transferLog(address from, address to, uint256 logIndex)
        private
        view
        returns (IReactive.LogRecord memory log)
    {
        log.chainId = SEPOLIA;
        log.contractAddress = address(token);
        log.topic0 = TRANSFER_TOPIC;
        log.topic1 = uint256(uint160(from));
        log.topic2 = uint256(uint160(to));
        log.data = abi.encode(5 ether);
        log.blockNumber = 100;
        log.opCode = 3;
        log.txHash = 0xABC;
        log.logIndex = logIndex;
    }

    function react(IReactive.LogRecord memory log) private {
        vm.prank(SYSTEM);
        monitor.react(log);
    }

    function deliverLastRequest(address reactive) private returns (bool) {
        ISystemContract.CallbackConfiguration_V_1_0 memory request = system.lastRequest();
        assertEq(request.chainId, SEPOLIA);
        assertEq(request.recipient, address(callback));
        assertEq(request.gasLimit, monitor.CALLBACK_GAS_LIMIT());
        // Reserve a conservative proxy overhead in this test.
        return proxy.deliver{gas: uint256(request.gasLimit) - 300_000}(request.recipient, reactive, request.payload);
    }
}
