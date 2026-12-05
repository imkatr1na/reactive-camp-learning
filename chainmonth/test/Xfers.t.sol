// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "forge-std/Test.sol";
import {IReactive} from "@reactive/src/interfaces/IReactive.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";
import {ISystemContract} from "@reactive/src/interfaces/ISystemContract.sol";
import {CampTestToken} from "../src/CampTestToken.sol";
import {XfersCallback} from "../src/XfersCallback.sol";
import {XfersMonitor} from "../src/XfersMonitor.sol";

contract XfersMockSystem {
    struct Subscription {
        uint256 chainId;
        address token;
        uint256 topic0;
    }

    Subscription[] public subscriptions;
    ISystemContract.CallbackConfiguration_V_1_0[] private requests;
    uint256 public unsubscribeCount;

    function subscribe(uint256 chainId_, address token_, uint256 topic0_, uint256, uint256, uint256) external {
        subscriptions.push(Subscription(chainId_, token_, topic0_));
    }

    function unsubscribe(uint256, address, uint256, uint256, uint256, uint256) external {
        unsubscribeCount += 1;
    }

    function requestCallbackV_1_0(ISystemContract.CallbackConfiguration_V_1_0 memory config_) external {
        requests.push(config_);
    }

    function debt(address) external pure returns (uint256) {
        return 0;
    }

    function requestCount() external view returns (uint256) {
        return requests.length;
    }

    function lastRequest() external view returns (ISystemContract.CallbackConfiguration_V_1_0 memory) {
        return requests[requests.length - 1];
    }

    receive() external payable {}
}

contract XfersMockProxy {
    function debt(address) external pure returns (uint256) {
        return 0;
    }

    function deliver(address recipient_, address reactive_, bytes memory payload_) external returns (bool success_) {
        assembly {
            mstore(add(payload_, 36), reactive_)
        }
        (success_,) = recipient_.call(payload_);
    }

    receive() external payable {}
}

contract XfersTest is Test {
    uint256 private constant ORIGIN_CHAIN_ID = 11155111;
    uint256 private constant DESTINATION_CHAIN_ID = 11155111;
    uint256 private constant LIMIT = 3;
    uint256 private constant TRANSFER_TOPIC_0 = 0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef;
    address private constant SYSTEM_ADDRESS = 0x8888888888888888888888888888888888888888;

    XfersMockSystem private system;
    XfersMockProxy private proxy;
    CampTestToken private token;
    XfersMonitor private monitor;
    XfersCallback private callback;

    function setUp() public {
        XfersMockSystem systemImplementation = new XfersMockSystem();
        vm.etch(SYSTEM_ADDRESS, address(systemImplementation).code);
        system = XfersMockSystem(payable(SYSTEM_ADDRESS));

        proxy = new XfersMockProxy();
        token = new CampTestToken(1_000_000 ether);
        monitor = new XfersMonitor{value: 0.5 ether}(address(token), DESTINATION_CHAIN_ID, LIMIT);
        callback = new XfersCallback{value: 0.02 ether}(IPayable(payable(address(proxy))), address(monitor));
        monitor.setCallback(address(callback));
    }

    function test_authorizedCallbackUpdatesCountAndTotalVolume() public {
        _react(123, 0xabc);
        _deliverLastRequest();
        _react(456, 0xdef);
        _deliverLastRequest();

        assertEq(callback.callbackCount(), 2);
        assertEq(callback.totalVolume(), 579);
        assertEq(callback.lastToken(), address(token));
        assertEq(callback.lastSourceTxHash(), 0xdef);
        assertEq(monitor.totalVolume(), 579);
        assertEq(monitor.lastTxHash(), 0xdef);
        assertGt(monitor.lastReactBlockNumber(), 0);
    }

    function test_callbackRejectsDirectEoaCall() public {
        bytes memory payload = abi.encodeWithSignature(
            "onTransfer(address,address,uint256,uint256)", address(monitor), address(token), 1, 2
        );

        vm.prank(address(0xCAFE));
        (bool success,) = address(callback).call(payload);

        assertFalse(success);
        assertEq(callback.callbackCount(), 0);
    }

    function test_callbackRejectsWrongReactiveAddress() public {
        bytes memory payload =
            abi.encodeWithSignature("onTransfer(address,address,uint256,uint256)", address(0), address(token), 1, 2);

        bool success = proxy.deliver(address(callback), address(0xBEEF), payload);

        assertFalse(success);
        assertEq(callback.callbackCount(), 0);
    }

    function test_remainingLimitUnsubscribes() public {
        _react(100, 1);
        _react(200, 2);
        _react(300, 3);

        assertEq(monitor.remaining(), 0);
        assertEq(system.unsubscribeCount(), 1);
        assertEq(system.requestCount(), LIMIT);
    }

    function _react(uint256 amount_, uint256 txHash_) private {
        IReactive.LogRecord memory log_;
        log_.chainId = ORIGIN_CHAIN_ID;
        log_.contractAddress = address(token);
        log_.topic0 = TRANSFER_TOPIC_0;
        log_.data = abi.encode(amount_);
        log_.opCode = 3;
        log_.txHash = txHash_;

        vm.prank(SYSTEM_ADDRESS);
        monitor.react(log_);
    }

    function _deliverLastRequest() private {
        ISystemContract.CallbackConfiguration_V_1_0 memory request_ = system.lastRequest();

        assertEq(request_.chainId, DESTINATION_CHAIN_ID);
        assertEq(request_.recipient, address(callback));
        assertEq(request_.gasLimit, monitor.CALLBACK_GAS_LIMIT());

        bool success = proxy.deliver(request_.recipient, address(monitor), request_.payload);
        assertTrue(success);
    }
}
