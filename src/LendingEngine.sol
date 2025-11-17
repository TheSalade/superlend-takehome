// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IAaveConnector} from "./interfaces/IAaveConnector.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title Gas-Efficient P2P Lending Matching Engine w/ Aave Yield
/// @author TRTtheSalad
/// @notice Lenders deposit → funds go straight to Aave and earn yield
///         Borrowers get matched by best rate then FIFO, partial fills allowed
///         Unmatched liquidity accrues yield, returned pro-rata on cancel

contract LendingEngine {

    struct LenderOrder {
        address owner;
        uint128 amount;// initial amount
        uint64 minRateBps;
        uint64 createdAt;
        uint128 remaining;
    }

    struct BorrowOrder {
        address owner;
        uint128 amount;
        uint64 maxRateBps;
        uint64 createdAt;
        uint128 remaining;
    }

    uint256 public constant BPS = 10_000;
    uint256 public constant BUCKET_SIZE = 25;// 25 bps buckets => 400 total buckets (0%=>100%)
    uint256 public constant MAX_BUCKETS = 400;

    IAaveConnector public immutable aave;
    address public immutable asset;

    // Bucket=>array of orders (FIFO inside bucket)
    mapping(uint256 => LenderOrder[]) public lenderBuckets;
    mapping(uint256 => BorrowOrder[]) public borrowBuckets;

    uint256 public totalUnmatchedPrincipal;// Total principal currently sitting unmatched in Aave (needed for pro-rata yield)

    mapping(address => uint256) public lenderBalance; // Withdrawable balances (matched loans or cancelled unmatched amounts)
    mapping(address => uint256) public borrowerBalance;

    event Deposited(address indexed lender, uint256 amount, uint256 rateBps);
    event BorrowRequested(address indexed borrower, uint256 amount, uint256 rateBps);
    event Matched(address lender, address borrower, uint256 amount, uint256 rateBps);
    event Withdrawn(address indexed user, uint256 amount);


    error ZeroAmount();
    error NoMatch();
    error BucketEmpty(uint256 bucketId);
    error InvalidIndex();

    constructor(address _asset, address _aaveConnector) {
        asset = _asset;
        aave = IAaveConnector(_aaveConnector);
        IERC20(_asset).approve(_aaveConnector, type(uint256).max);
    }

    /// @notice Deposit lender liquidity – funds go to Aave immediately and start earning yield
    function deposit(uint128 amount, uint64 minRateBps) external {
        if (amount == 0) revert ZeroAmount();
        uint256 bucketId = uint256(minRateBps) / BUCKET_SIZE;

        lenderBuckets[bucketId].push(LenderOrder({
            owner: msg.sender,
            amount: amount,
            minRateBps: minRateBps,
            createdAt: uint64(block.timestamp),
            remaining: amount
        }));

        IERC20(asset).transferFrom(msg.sender, address(this), amount);
        aave.deposit(amount);
        totalUnmatchedPrincipal += amount;

        emit Deposited(msg.sender, amount, minRateBps);
    }

    /// @notice Borrow request – just enters the queue, no collateral for the MVP
    function requestBorrow(uint128 amount, uint64 maxRateBps) external {
        if (amount == 0) revert ZeroAmount();
        uint256 bucketId = uint256(maxRateBps) / BUCKET_SIZE;

        borrowBuckets[bucketId].push(BorrowOrder({
            owner: msg.sender,
            amount: amount,
            maxRateBps: maxRateBps,
            createdAt: uint64(block.timestamp),
            remaining: amount
        }));

        emit BorrowRequested(msg.sender, amount, maxRateBps);
    }

    /// @notice Match orders – bounded by maxItems to keep gas predictable
    ///         Starts from lowest lender rate and highest borrower rate
    function matchOrders(uint256 maxItems) external {
        uint256 matched = 0;
        for (uint256 lBucket = 0; lBucket < MAX_BUCKETS && matched < maxItems; lBucket++) {
            if (lenderBuckets[lBucket].length == 0) continue;
            
            // Scan from highest borrower bucket downwards
            for (uint256 bBucket = MAX_BUCKETS - 1; bBucket >= lBucket && matched < maxItems && bBucket != type(uint256).max; bBucket--) {
                if (borrowBuckets[bBucket].length == 0) continue;

                LenderOrder storage lender = lenderBuckets[lBucket][0];
                BorrowOrder storage borrower = borrowBuckets[bBucket][0];

                if (lender.minRateBps > borrower.maxRateBps) continue;

                uint128 fillAmount = lender.remaining < borrower.remaining ? lender.remaining : borrower.remaining;
                _executeMatch(lender, borrower, fillAmount, lender.minRateBps, lBucket, bBucket);

                matched++;
            }
        }
    }

    function _executeMatch(
        LenderOrder storage lender,
        BorrowOrder storage borrower,
        uint128 amount,
        uint256 rateBps,
        uint256 lBucket,
        uint256 bBucket
    ) internal {
        // Withdraw only matched amount from Aave (principal only, yield stays in pool)
        aave.withdraw(amount);
        IERC20(asset).transfer(borrower.owner, amount);

        lender.remaining -= amount;
        borrower.remaining -= amount;

        // Update lender withdrawable balance (placeholder for loan principal)
        lenderBalance[lender.owner] += amount;

        totalUnmatchedPrincipal -= amount;

        if (lender.remaining == 0) {
            _popLender(lBucket);
        }
        if (borrower.remaining == 0) {
            _popBorrower(bBucket);
        }

        emit Matched(lender.owner, borrower.owner, amount, rateBps);
    }

    /// @notice Cancel a lender order and get back principal + pro-rata accrued yield
    /// @dev Yield = (user_principal / total_unmatched) * total_accrued_yield
    function cancelLenderOrder(uint256 bucketId, uint256 index) external {
        LenderOrder[] storage orders = lenderBuckets[bucketId];
        if (index >= orders.length) revert InvalidIndex();

        LenderOrder storage order = orders[index];
        require(order.owner == msg.sender, "Not owner");
        require(order.remaining > 0, "Already filled");

        uint128 remaining = order.remaining;
        order.remaining = 0;

        // pro-rata yield calculation
        uint256 currentPool = aave.getBalance();
        uint256 totalYield = currentPool > totalUnmatchedPrincipal ? currentPool - totalUnmatchedPrincipal : 0;
        uint256 proRataYield = totalUnmatchedPrincipal > 0 ? (uint256(remaining) * totalYield) / totalUnmatchedPrincipal : 0;
        uint256 toWithdraw = uint256(remaining) + proRataYield;

        aave.withdraw(toWithdraw);
        IERC20(asset).transfer(msg.sender, toWithdraw);

        totalUnmatchedPrincipal -= remaining;

        // remove from FIFO array
        for (uint256 i = index; i < orders.length - 1; i++) {
            orders[i] = orders[i + 1];
        }
        orders.pop();
    }

    /// @notice Withdraw any available balance (matched loans or cancelled funds)
    function withdraw() external {
        uint256 amount = lenderBalance[msg.sender];
        if (amount == 0) revert ZeroAmount();

        lenderBalance[msg.sender] = 0;
        IERC20(asset).transfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    // cheap array pop (shift instead of swap+pop)
    function _popLender(uint256 bucketId) internal {
        LenderOrder[] storage orders = lenderBuckets[bucketId];
        uint256 len = orders.length;
        if (len == 0) revert BucketEmpty(bucketId);

        for (uint256 i = 0; i < len - 1; i++) {
            orders[i] = orders[i + 1];
        }
        orders.pop();
    }

    function _popBorrower(uint256 bucketId) internal {
        BorrowOrder[] storage orders = borrowBuckets[bucketId];
        uint256 len = orders.length;
        if (len == 0) revert BucketEmpty(bucketId);

        for (uint256 i = 0; i < len - 1; i++) {
            orders[i] = orders[i + 1];
        }
        orders.pop();
    }
}