// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IAaveConnector {
    function deposit(uint256 amount) external;
    function withdraw(uint256 amount) external;
    function getBalance() external view returns (uint256);
}