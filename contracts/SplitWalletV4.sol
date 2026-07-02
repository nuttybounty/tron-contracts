// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/utils/Context.sol";
import "@openzeppelin/contracts/utils/Address.sol";
import "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts/proxy/transparent/ProxyAdmin.sol";
import "./SafeERC20.sol";
import "./ServiceErrors.sol";

contract SplitWalletV4 is Initializable,Context {
    event PayeeAdded(address indexed account, address indexed withdrawAddress, uint256 indexed shares);
    event PaymentReleased(address indexed to, uint256 amount);
    event ERC20PaymentReleased(IERC20 indexed token, address indexed to, uint256 amount);
    event ERC20TokensReleased(address indexed account, address[] tokens, uint256[] amounts);
    event PaymentReceived(address indexed from, uint256 amount);
    event Deployed(uint16 indexed serviceType, uint16 indexed subServiceType, uint16 majorVersion, uint16 minorVersion);
    event Activated(address indexed manager, address indexed proxyAdmin);
    event TokenClaimed(address[] tokens, uint256[] totalClaimed, uint256 walletsProcessed);
    event ReceiptWalletsAdded(address indexed token, address[] wallets);

    uint256 private _totalShares;
    uint256 private _totalReleased;

    mapping(address => uint256) private _shares;
    mapping(address => uint256) private _released;
    mapping(address => address) private _withdraws;
    mapping(address => bool) private _isReceiptWallet;

    address[] private _payees;
    uint256[] private _payeesShares;
    address[] private _receiptWallets;

    mapping(IERC20 => uint256) private _erc20TotalReleased;
    mapping(IERC20 => mapping(address => uint256)) private _erc20Released;

    uint16 internal constant SERVICE_TYPE = 8;
    uint16 internal constant SUB_SERVICE_TYPE = 1;
    uint16 internal constant MAJOR_VERSION = 1;
    uint16 internal constant MINOR_VERSION = 1;
    
    address public owner;
    address public splitWalletManager;
    bool public activated;
    mapping(address => mapping(address => bool)) private _isReceiptWalletApprovedForToken;

    // reserved slot for future update
    uint256[48] private __gap;
    
    /**
     * @dev Simplified initialization function
     */
    function initialize(
        address owner_,
        address[] memory payees_,
        uint256[] memory shares_,
        address[] memory withdraws_
    ) public initializer {
        if (owner_ == address(0)) revert ServiceErrors.InvalidOwnerAddress();
        uint256 payeesLength = payees_.length;
        if (payeesLength != shares_.length) revert ServiceErrors.PayeesLengthMismatch();
        if (payeesLength != withdraws_.length) revert ServiceErrors.WithdrawAddressesLengthMismatch();
        if (payeesLength == 0) revert ServiceErrors.ZeroPayees();

        owner = owner_;
        
        for (uint256 i = 0; i < payeesLength; i++) {
            _addPayee(payees_[i], withdraws_[i], shares_[i]);
        }

        emit Deployed(SERVICE_TYPE, SUB_SERVICE_TYPE, MAJOR_VERSION, MINOR_VERSION);
    }

    /**
     * @dev Activate this split wallet after deployment by binding the MPC manager.
     * The bootstrap owner is the deployment merchant. After activation all
     * management and upgrade authority moves to the manager.
     */
    function activate(address manager, address proxyAdmin_) external {
        if (activated) revert ServiceErrors.AlreadyActivated();
        if (msg.sender != owner) revert ServiceErrors.InvalidOwnerCaller();
        if (manager == address(0)) revert ServiceErrors.InvalidSplitWalletManager();
        if (proxyAdmin_ == address(0)) revert ServiceErrors.InvalidProxyAdmin();

        ProxyAdmin proxyAdminContract = ProxyAdmin(proxyAdmin_);
        if (proxyAdminContract.owner() != address(this)) revert ServiceErrors.InvalidProxyAdminOwner();

        splitWalletManager = manager;
        activated = true;

        proxyAdminContract.transferOwnership(manager);
        emit Activated(manager, proxyAdmin_);
    }

    /**
     * @dev Modifier: Only payees can call
     */
    modifier onlyPayee() {
        require(_shares[msg.sender] > 0, "SplitWallet: caller is not authorized");
        _;
    }

    /**
     * @dev Modifier: Only the receipt wallet manager can register receipt wallets.
     */
    modifier onlySplitWalletManager() {
        if (!activated) revert ServiceErrors.SplitWalletNotActivated();
        if (msg.sender != splitWalletManager) revert ServiceErrors.InvalidSplitWalletManagerCaller();
        _;
    }
    
    /**
     * @dev Check if address is a payee
     * @param account_ Address to check
     * @return true if payee, false otherwise
     */
    function isPayee(address account_) public view returns (bool) {
        return _shares[account_] > 0;
    }
    
    /**
     * @dev Batch add EOA addresses to the receipt list. The caller must be the receipt wallet manager,
     *      and each address must have approved the current contract for at least `minAllowance` tokens.
     * @param token The address of the ERC20 token
     * @param wallets Array of EOA addresses
     * @param minAllowance The minimum allowance amount
     */
    function addReceiptWallets(
        address token,
        address[] calldata wallets,
        uint256 minAllowance
    ) external onlySplitWalletManager {
        if (token == address(0)) revert ServiceErrors.InvalidTokenAddress();
        if (minAllowance == 0) revert ServiceErrors.ReceiptWalletMinAllowanceZero();

        IERC20 erc20Token = IERC20(token);
        for (uint256 i = 0; i < wallets.length; i++) {
            address wallet = wallets[i];
            require(wallet != address(0), "SplitWallet: zero address");
            if (erc20Token.allowance(wallet, address(this)) < minAllowance) {
                revert ServiceErrors.InsufficientAllowance();
            }

            if (!_isReceiptWallet[wallet]) {
                _receiptWallets.push(wallet);
                _isReceiptWallet[wallet] = true;
            }
            _isReceiptWalletApprovedForToken[wallet][token] = true;
        }
        emit ReceiptWalletsAdded(token, wallets);
    }

    function getAllReceiptWallets() external view returns (address[] memory) {
        return _receiptWallets;
    }

    function getReceiptWalletCount() public view returns (uint256) {
        return _receiptWallets.length;
    }
    
    function isReceiptWallet(address wallet) external view returns (bool) {
        return _isReceiptWallet[wallet];
    }

    function isReceiptWalletApprovedForToken(address wallet, address token) external view returns (bool) {
        return _isReceiptWalletApprovedForToken[wallet][token];
    }

    /**
     * @dev Get payee's withdrawal address
     * @param payee_ Payee address
     * @return Withdrawal address
     */
    function getWithdrawAddress(address payee_) public view returns (address) {
        if(_shares[payee_] <= 0) revert ServiceErrors.NoShares();
        return _withdraws[payee_];
    }

    /**
     * @dev Set withdraw address
     */
    function setWithdrawAddress(address _withdrawAddress) public onlyPayee {
        if(_withdrawAddress == address(0)) revert ServiceErrors.ZeroWithdrawAddress();
        if(_withdrawAddress == address(this)) revert ServiceErrors.InvalidWithdrawAddress();
        if(_withdrawAddress == _withdraws[msg.sender]) revert ServiceErrors.WithdawAddressAlreadySetted();

        for(uint256 i=0;i < _payees.length;i++){
            if(_withdrawAddress == _withdraws[_payees[i]]){
                revert ServiceErrors.WithdawAddressAlreadySetted();
            }
        }
        _withdraws[msg.sender]=_withdrawAddress;
    }

    /**
     * @dev Receive ETH
     */
    receive() external payable virtual {
        emit PaymentReceived(_msgSender(), msg.value);
    }

    /**
     * @dev Get total shares
     */
    function totalShares() public view returns (uint256) {
        return _totalShares;
    }

    /**
     * @dev Get total released ETH
     */
    function totalReleased() public view returns (uint256) {
        return _totalReleased;
    }

    /**
     * @dev Get total released ERC20
     */
    function totalReleasedERC20(IERC20 token) public view returns (uint256) {
        return _erc20TotalReleased[token];
    }

    /**
     * @dev Get account shares
     */
    function shares(address account) public view returns (uint256) {
        return _shares[account];
    }

    /**
     * @dev Get account released ETH
     */
    function released(address account) public view returns (uint256) {
        return _released[account];
    }

    /**
     * @dev Get account released ERC20
     */
    function releasedERC20(IERC20 token, address account) public view returns (uint256) {
        return _erc20Released[token][account];
    }

    /**
     * @dev Get payee address
     */
    function payee(uint256 index) public view returns (address) {
        return _payees[index];
    }

    /**
     * @dev Get all payee information
     */
    function payeesInfo() public view returns (uint256, address[] memory, uint256[] memory, address[] memory) {
        address[] memory withdrawAddresses = new address[](_payees.length);
        for (uint256 i = 0; i < _payees.length; i++) {
            withdrawAddresses[i] = _withdraws[_payees[i]];
        }
        return (_totalShares, _payees, _payeesShares, withdrawAddresses);
    }
    
    /**
     * @dev Get account withdrawable ETH balance (excluding receiptWallet)
     */
    function balance(address account) public view returns (uint256) {
        uint256 totalReceived = address(this).balance + totalReleased();        
        return _pendingPayment(account, totalReceived, released(account));
    }
    
    /**
     * @dev Get total claimable ERC20 Token amount from all ReceiptWallets
     */
    function balanceERC20(IERC20 token, address account) public view returns (uint256) {
        uint256 totalReceived = token.balanceOf(address(this)) + totalReleasedERC20(token);        
        return _pendingPayment(account, totalReceived, releasedERC20(token, account));
    }
    
    /**
     * @dev Release ETH to corresponding withdrawal address
     */
    function releaseETH(address payable account) public virtual {
        if (_shares[account] == 0) revert ServiceErrors.NoShares();

        uint256 payment = balance(account);
        if (payment == 0) revert ServiceErrors.NotDuePayment();

        _totalReleased += payment;
        unchecked {
            _released[account] += payment;
        }

        address withdrawAddress = _withdraws[account];
        Address.sendValue(payable(withdrawAddress), payment);
        emit PaymentReleased(withdrawAddress, payment);
    }

    /**
     * @dev Batch release multiple ERC20 tokens to corresponding withdrawal address
     * @param tokens Token address array to release
     * @param account Payee account
     */
    function releaseERC20Tokens(address[] calldata tokens, address account) public virtual {
        if (_shares[account] == 0) revert ServiceErrors.NoShares();
        if (tokens.length == 0) revert ServiceErrors.EmptyTokenArray();

        uint256[] memory amounts = new uint256[](tokens.length);
        address withdrawAddress = _withdraws[account];

        for (uint256 i = 0; i < tokens.length; i++) {
            IERC20 token = IERC20(tokens[i]);
            uint256 payment = balanceERC20(token, account);
            
            if (payment > 0) {
                _erc20TotalReleased[token] += payment;
                unchecked {
                    _erc20Released[token][account] += payment;
                }
                SafeERC20.safeTransfer(token, withdrawAddress, payment);
                
                // Also emit single token release event (maintain backward compatibility)
                emit ERC20PaymentReleased(token, withdrawAddress, payment);
            }
            
            amounts[i] = payment;
        }

        // Emit batch release event
        emit ERC20TokensReleased(account, tokens, amounts);
    }

    /**
     * @dev Calculate pending payment amount
     */
    function _pendingPayment(
        address account,
        uint256 totalReceived,
        uint256 alreadyReleased
    ) private view returns (uint256) {
        return (totalReceived * _shares[account]) / _totalShares - alreadyReleased;
    }
    
    /**
     * @dev Add payee
     */
    function _addPayee(address account, address withdrawAddress, uint256 shares_) private {
        if(account==address(0)) revert ServiceErrors.ZeroPayeeAddress();
        if(withdrawAddress==address(0)) revert ServiceErrors.ZeroWithdrawAddress();
        if(withdrawAddress == address(this)) revert ServiceErrors.InvalidWithdrawAddress(); // Additional check
        if(shares_ <=0) revert ServiceErrors.ZeroShares();
        if(_shares[account] != 0) revert ServiceErrors.AccountNotDuePayment();

        _payees.push(account);
        _payeesShares.push(shares_);
        _shares[account] = shares_;
        _withdraws[account] = withdrawAddress;
        _totalShares = _totalShares + shares_;
        emit PayeeAdded(account, withdrawAddress, shares_);
    }

    /**
     * @dev Collect multiple ERC20 tokens from EOA addresses within a specified range (only callable by payee)
     * @param tokens Array of token addresses
     * @param minAmounts Minimum claim amount for each token (one-to-one with `tokens`)
     * @param startIndex Start index (inclusive)
     * @param endIndexExcluded End index (exclusive)
     * @return totalClaimed Total amount actually claimed for each token
     */
    function claimReceiptERC20Tokens(
        address[] calldata tokens,
        uint256[] calldata minAmounts,
        uint256 startIndex,
        uint256 endIndexExcluded
    ) external onlyPayee returns (uint256[] memory totalClaimed) {
        if (tokens.length != minAmounts.length) revert ServiceErrors.TokensAndMinAmountsLengthMismatch();
        if (startIndex >= endIndexExcluded) revert ServiceErrors.InvalidRange();

        uint256 totalWallets = _receiptWallets.length;
        if (endIndexExcluded > totalWallets) revert ServiceErrors.InvalidEndIndex();

        for (uint256 i = 0; i < minAmounts.length; i++) {
            if (minAmounts[i] == 0) revert ServiceErrors.ReleaseMinAmountZero();
        }

        totalClaimed = new uint256[](tokens.length);

        for (uint256 i = startIndex; i < endIndexExcluded; i++) {
            address from = _receiptWallets[i];

            for (uint256 j = 0; j < tokens.length; j++) {
                if (!_isReceiptWalletApprovedForToken[from][tokens[j]]) {
                    continue;
                }

                IERC20 token = IERC20(tokens[j]);
                uint256 _balance = token.balanceOf(from);

                if (_balance >= minAmounts[j]) {
                    uint256 allowance = token.allowance(from, address(this));
                    if (allowance >= _balance) {
                        SafeERC20.safeTransferFrom(token, from, address(this), _balance);
                        totalClaimed[j] += _balance;
                    }
                }
            }
        }

        uint256 walletsProcessed = endIndexExcluded - startIndex;
        emit TokenClaimed(tokens, totalClaimed, walletsProcessed);
    }

    /**
     * @dev Queries the claimable native token (ETH/TRX) balance of receipt wallets within a specified range.
     *      Native tokens cannot be pulled via `transferFrom` and require an MPC Client to sign and actively transfer from each receipt wallet to the contract.
     *      This method is used to estimate the claimable amount, based on which the MPC Client decides whether to execute the sweep.
     * @param minAmount Minimum claim amount (filters out dust balances)
     * @param startIndex Start index (inclusive)
     * @param endIndexExcluded End index (exclusive)
     * @return totalBalance Total native token balance meeting the minimum amount
     * @return walletCount Number of wallets with a balance
     */
    function queryReceiptNativeBalance(
        uint256 minAmount,
        uint256 startIndex,
        uint256 endIndexExcluded
    ) external view returns (uint256 totalBalance, uint256 walletCount) {
        if (startIndex >= endIndexExcluded) revert ServiceErrors.InvalidRange();

        uint256 totalWallets = _receiptWallets.length;
        if (endIndexExcluded > totalWallets) revert ServiceErrors.InvalidEndIndex();

        for (uint256 i = startIndex; i < endIndexExcluded; i++) {
            uint256 bal = _receiptWallets[i].balance;
            if (bal >= minAmount) {
                totalBalance += bal;
                walletCount++;
            }
        }
    }
}
