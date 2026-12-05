// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script, console} from "forge-std/Script.sol";

import {CampTestToken} from "../src/CampTestToken.sol";
import {XfersMonitor} from "../src/XfersMonitor.sol";
import {XfersCallback} from "../src/XfersCallback.sol";
import {IPayable} from "@reactive/src/interfaces/IPayable.sol";

contract DeployCampTestToken is Script {
    function run() external {
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));

        CampTestToken token = new CampTestToken(1_000_000 ether);

        vm.stopBroadcast();

        console.log("ORIGIN_ADDR", address(token));
    }
}

contract DeployXfersMonitor is Script {
    function run() external {
        address tokenAddress = vm.envAddress("ORIGIN_ADDR");
        uint256 destinationChainId = vm.envUint("DESTINATION_CHAIN_ID");

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));

        XfersMonitor monitor = new XfersMonitor{value: 0.1 ether}(tokenAddress, destinationChainId, 3);

        vm.stopBroadcast();

        console.log("REACTIVE_ADDR", address(monitor));
    }
}

contract DeployXfersCallback is Script {
    function run() external {
        address callbackProxy = vm.envAddress("CALLBACK_PROXY");
        address reactiveAddress = vm.envAddress("REACTIVE_ADDR");

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));

        XfersCallback callback = new XfersCallback{value: 0.005 ether}(IPayable(payable(callbackProxy)), reactiveAddress);

        vm.stopBroadcast();

        console.log("CALLBACK_ADDR", address(callback));
    }
}

contract SetXfersCallback is Script {
    function run() external {
        address reactiveAddress = vm.envAddress("REACTIVE_ADDR");
        address callbackAddress = vm.envAddress("CALLBACK_ADDR");
        address trackedWallet = vm.envOr("TRACKED_WALLET", address(0));

        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        XfersMonitor monitor = XfersMonitor(payable(reactiveAddress));
        if (trackedWallet == address(0)) {
            monitor.setCallback(callbackAddress);
        } else {
            monitor.setWalletCallback(callbackAddress, trackedWallet);
        }
        vm.stopBroadcast();
    }
}
