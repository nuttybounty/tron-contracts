// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ServiceErrors Custom Errors
/// @notice Centralized management of all custom errors
library ServiceErrors {
    error AlreadyInitialized();

    // Permission and configuration errors
    error InvalidOwnerAddress();
    error InvalidOwnerCaller();
    error InvalidFactoryAddress();
    error InvalidSplitWalletManager();
    error InvalidSplitWalletManagerCaller();
    error InvalidProxyAdmin();
    error InvalidProxyAdminOwner();
    error AlreadyActivated();
    error SplitWalletNotActivated();
    
    // Array length errors
    error EmptyTokenArray();
    error WalletCountMustLargerThanZero();
    error PayeesLengthMismatch();
    error SharesLengthMismatch();
    error WithdrawAddressesLengthMismatch();
    error TokensAndMinAmountsLengthMismatch();
    
    // Input validation errors
    error ZeroPayees();
    error InvalidRange();
    error InvalidEndIndex();
    error ReleaseMinAmountZero();
    error InvalidWithdrawAddress();
    error WithdawAddressAlreadySetted();
    error InvalidTokenAddress();
    
    // Payment related errors
    error NoShares();
    error NotDuePayment();
    error ZeroShares();
    error ZeroPayment();
    error AccountHasNoShares();
    error AccountNotDuePayment();
    error ZeroPayeeAddress();
    error ZeroWithdrawAddress();

    // ReceiptWallet custom errors
    error InvalidSplitWalletAddress();
    error InvalidClaimerAddress();
    error TokensLengthMismatch();
    error ClaimMinAmountZero();
    error ETHClaimFailed();
    error BalanceLessThanMinAmount();
    error InsufficientAllowance();
    error ReceiptWalletMinAllowanceZero();

    error OwnerLessThanTwo();
    error InsufficientSignatures();
    error SignaturesExceed();
    error TransactionAlreadyExecuted();
}
