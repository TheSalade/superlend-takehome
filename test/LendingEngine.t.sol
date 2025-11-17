// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import {LendingEngine} from "../src/LendingEngine.sol";
import {MockAaveConnector} from "../src/AaveConnector.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

contract LendingEngineTest is Test {
    LendingEngine engine;
    MockAaveConnector aave;
    MockERC20 usdc;

    address lender = address(0x1);
    address borrower = address(0x2);

    function setUp() public {
        usdc = new MockERC20("USDC", "USDC", 6);
        aave = new MockAaveConnector(address(usdc));
        engine = new LendingEngine(address(usdc), address(aave));

        usdc.mint(lender, 1000e6);
        usdc.mint(borrower, 1000e6);
    }

    function test_deposit_and_match_full() public {
        vm.startPrank(lender);
        usdc.approve(address(engine), 500e6);
        engine.deposit(500e6, 500); // 5.00%
        vm.stopPrank();

        vm.startPrank(borrower);
        engine.requestBorrow(500e6, 600); // 6.00%
        vm.stopPrank();

        engine.matchOrders(10);

        assertEq(usdc.balanceOf(borrower), 1500e6); // Initial 1000 + 500 borrowed
        assertEq(engine.lenderBalance(lender), 500e6);
    }

    function test_partial_match() public {
        vm.startPrank(lender);
        usdc.approve(address(engine), 1000e6);
        engine.deposit(1000e6, 500);
        vm.stopPrank();

        vm.startPrank(borrower);
        engine.requestBorrow(400e6, 600);
        vm.stopPrank();

        engine.matchOrders(1);

        assertEq(usdc.balanceOf(borrower), 1400e6); // Initial 1000 + 400
        assertEq(engine.lenderBalance(lender), 400e6);
    }

    function test_cancel_with_yield() public {
        vm.startPrank(lender);
        usdc.approve(address(engine), 1000e6);
        engine.deposit(1000e6, 500);
        vm.stopPrank();

        // Simulate 10days of yield
        aave.simulateYield(10);

        // Cancel (bucket 500/25 = 20)
        vm.prank(lender);
        engine.cancelLenderOrder(20, 0);

        // 1000e6 + 10% = 1100e6, accept +/- 0.1% error of rounding
        assertApproxEqAbs(usdc.balanceOf(lender), 1100e6, 1e6);
    }

    function test_rate_priority() public {
        // Lender A: 1000 @ 4% (bucket 16)
        vm.startPrank(lender);
        usdc.approve(address(engine), 1000e6);
        engine.deposit(1000e6, 400);
        vm.stopPrank();

        // Lender B: 1000 @ 5% (bucket 20)
        address lenderB = address(0x3);
        usdc.mint(lenderB, 1000e6);
        vm.startPrank(lenderB);
        usdc.approve(address(engine), 1000e6);
        engine.deposit(1000e6, 500);
        vm.stopPrank();

        // Borrower: 1500 @ 6% (bucket 24)
        vm.startPrank(borrower);
        engine.requestBorrow(1500e6, 600);
        vm.stopPrank();

        engine.matchOrders(10);

        // Lender A (lower rate) matched first
        assertEq(engine.lenderBalance(lender), 1000e6);
        assertEq(engine.lenderBalance(lenderB), 500e6);
    }
}