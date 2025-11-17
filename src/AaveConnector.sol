// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IAaveConnector} from "./interfaces/IAaveConnector.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol"; 

/// @dev Simple mock of Aave V3 Pool – only used for the take-home
contract MockAaveConnector is IAaveConnector {
    mapping(address => uint256) public deposited;
    address public immutable asset;

    constructor(address _asset) {
        asset = _asset;
    }

    function deposit(uint256 amount) external override {
        IERC20(asset).transferFrom(msg.sender, address(this), amount);
        deposited[asset] += amount;
    }

    function withdraw(uint256 amount) external override {
        require(deposited[asset] >= amount, "Insufficient Aave balance");
        deposited[asset] -= amount;
        
        IERC20(asset).transfer(msg.sender, amount);
    }

    // +1% per day – just for testing yield accrual
    function simulateYield(uint256 daysPassed) external {
        uint256 yield = deposited[asset] * daysPassed / 100;
        MockERC20(asset).mint(address(this), yield);
        deposited[asset] += yield;
    }

    // Get current balance with yield
    function getBalance() external view returns (uint256) {
        return deposited[asset];
    }
}