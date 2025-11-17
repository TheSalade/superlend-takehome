// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {LendingEngine} from "../src/LendingEngine.sol";
import {MockAaveConnector} from "../src/AaveConnector.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";

contract Deploy is Script {
    function run() external {
        vm.startBroadcast();

        MockERC20 usdc = new MockERC20("USDC", "USDC", 6);
        MockAaveConnector aave = new MockAaveConnector(address(usdc));
        LendingEngine engine = new LendingEngine(address(usdc), address(aave));

        vm.stopBroadcast();
    }
}