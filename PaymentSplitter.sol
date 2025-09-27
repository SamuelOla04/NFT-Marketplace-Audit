// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./interfaces/IPaymentSplitter.sol";
import "./utils/SafeTransfer.sol";

/**
 * @title PaymentSplitter
 * @dev Handles royalty distribution for creators and marketplace fees
 * @notice This contract manages payment distribution among multiple payees with different share percentages
 */
contract PaymentSplitter is IPaymentSplitter, ReentrancyGuard, Ownable, Pausable {
    using SafeTransfer for address;
    using SafeERC20 for IERC20;

    // State variables
    uint256 public totalShares;
    uint256 public totalReleased;
    uint256 public payeeCount;
    
    // Mapping from payee address to their share information
    mapping(address => PayeeInfo) public payees;
    
    // Array of all payee addresses
    address[] public payeeAddresses;
    
    // Mapping to track if an address is a payee
    mapping(address => bool) public payeeStatus;
    
    // Mapping to track payee index in array for O(1) removal
    mapping(address => uint256) public payeeIndex;
    
    // Security constants
    uint256 public constant MAX_PAYEES = 50; // Maximum number of payees
    uint256 public constant MAX_PAYEES_PER_OPERATION = 20; // Maximum payees per batch operation
    uint256 public constant MIN_EMERGENCY_WITHDRAW_DELAY = 1 days; // Minimum delay for emergency withdraw
    uint256 public constant MAX_EMERGENCY_WITHDRAW_DELAY = 30 days; // Maximum delay for emergency withdraw
    
    // Configurable emergency withdraw delay
    uint256 public emergencyWithdrawDelay = 7 days;
    uint256 public constant emergencyWithdrawDelayBlocks = 50400; // ~7 days at 12s block time
    
    // Emergency withdraw state
    uint256 public emergencyWithdrawRequestTime;
    bool public emergencyWithdrawRequested;
    
    // ERC20 token tracking
    mapping(address => uint256) public totalReleasedERC20;
    mapping(address => mapping(address => uint256)) public releasedERC20;

    // Custom errors
    error InvalidAddress();
    error InvalidShares();
    error PayeeAlreadyExists();
    error PayeeNotFound();
    error NoSharesToRelease();
    error TransferFailed();
    error InsufficientBalance();
    error ZeroShares();
    error MaxPayeesExceeded();
    error OperationLimitExceeded();
    error EmergencyWithdrawNotRequested();
    error EmergencyWithdrawDelayNotMet();
    error EmergencyWithdrawAlreadyRequested();

    // Modifiers
    modifier onlyPayee() {
        if (!payeeStatus[msg.sender]) {
            revert PayeeNotFound();
        }
        _;
    }

    modifier validPayee(address account) {
        if (account == address(0)) {
            revert InvalidAddress();
        }
        _;
    }

    modifier operationLimit(uint256 limit) {
        if (limit > MAX_PAYEES_PER_OPERATION) {
            revert OperationLimitExceeded();
        }
        _;
    }

    constructor() {}

    /**
     * @dev Add a new payee with specified shares
     * @param account The payee address
     * @param shares The number of shares for this payee
     */
    function addPayee(address account, uint256 shares) 
        external 
        override 
        onlyOwner 
        validPayee(account) 
        whenNotPaused 
    {
        if (shares == 0) {
            revert ZeroShares();
        }
        if (payeeStatus[account]) {
            revert PayeeAlreadyExists();
        }
        if (payeeCount >= MAX_PAYEES) {
            revert MaxPayeesExceeded();
        }

        payees[account] = PayeeInfo({
            account: account,
            shares: shares,
            totalReleased: 0
        });

        payeeAddresses.push(account);
        payeeIndex[account] = payeeAddresses.length - 1;
        payeeStatus[account] = true;
        payeeCount++;
        totalShares += shares;

        emit PayeeAdded(account, shares);
    }

    /**
     * @dev Remove a payee from the splitter
     * @param account The payee address to remove
     */
    function removePayee(address account) 
        external 
        override 
        onlyOwner 
        validPayee(account) 
        whenNotPaused 
        nonReentrant
    {
        if (!payeeStatus[account]) {
            revert PayeeNotFound();
        }

        PayeeInfo memory payeeInfo = payees[account];
        
        // Calculate pending payment before state update
        uint256 pendingPayment = getPendingPayment(account);
        
        // Update state variables first (checks-effects-interactions pattern)
        delete payees[account];
        payeeStatus[account] = false;
        payeeCount--;
        totalShares -= payeeInfo.shares;

        // Remove from payeeAddresses array (O(1) operation using index mapping)
        uint256 index = payeeIndex[account];
        uint256 lastIndex = payeeAddresses.length - 1;
        
        if (index != lastIndex) {
            // Move last element to the deleted spot
            address lastPayee = payeeAddresses[lastIndex];
            payeeAddresses[index] = lastPayee;
            payeeIndex[lastPayee] = index;
        }
        
        payeeAddresses.pop();
        delete payeeIndex[account];

        // Release any pending payments after state update
        if (pendingPayment > 0) {
            _releaseForRemovedPayee(payable(account), pendingPayment);
        }

        emit PayeeRemoved(account);
    }

    /**
     * @dev Update the shares for an existing payee
     * @param account The payee address
     * @param newShares The new number of shares
     */
    function updateShares(address account, uint256 newShares) 
        external 
        override 
        onlyOwner 
        validPayee(account) 
        whenNotPaused 
        nonReentrant
    {
        if (!payeeStatus[account]) {
            revert PayeeNotFound();
        }
        if (newShares == 0) {
            revert ZeroShares();
        }

        PayeeInfo storage payeeInfo = payees[account];
        uint256 oldShares = payeeInfo.shares;
        
        // Calculate pending payment before state update
        uint256 pendingPayment = getPendingPayment(account);
        
        // Update shares first (checks-effects-interactions pattern)
        totalShares = totalShares - oldShares + newShares;
        payeeInfo.shares = newShares;

        // Release any pending payments after state update
        if (pendingPayment > 0) {
            _release(payable(account));
        }

        emit SharesUpdated(account, oldShares, newShares);
    }

    /**
     * @dev Release payment to a specific payee
     * @param account The payee address to release payment to
     */
    function release(address payable account) 
        external 
        override 
        nonReentrant 
        whenNotPaused 
    {
        _release(account);
    }

    /**
     * @dev Release ERC20 token payment to a specific payee
     * @param token The ERC20 token address
     * @param account The payee address to release payment to
     */
    function releaseERC20(IERC20 token, address account) 
        external 
        nonReentrant 
        whenNotPaused 
    {
        _releaseERC20(token, account);
    }

    /**
     * @dev Release payments to all payees (legacy function with gas limit)
     */
    function releaseAll() 
        external 
        override 
        nonReentrant 
        whenNotPaused 
    {
        releaseAllPaginated(0, MAX_PAYEES_PER_OPERATION);
    }

    /**
     * @dev Release payments to payees with pagination
     * @param offset Starting index
     * @param limit Maximum number of payees to process
     */
    function releaseAllPaginated(uint256 offset, uint256 limit) 
        public 
        whenNotPaused 
        operationLimit(limit)
    {
        uint256 end = offset + limit;
        if (end > payeeAddresses.length) {
            end = payeeAddresses.length;
        }
        
        // OPTIMIZATION: Batch state updates to avoid costly operations in loop
        uint256 totalPaymentAmount = 0;
        address[] memory eligiblePayees = new address[](end - offset);
        uint256[] memory paymentAmounts = new uint256[](end - offset);
        uint256 eligibleCount = 0;
        
        // First pass: collect eligible payees and amounts
        for (uint256 i = offset; i < end; i++) {
            address payee = payeeAddresses[i];
            if (payeeStatus[payee]) {
                uint256 payment = getPendingPayment(payee);
                if (payment > 0) {
                    eligiblePayees[eligibleCount] = payee;
                    paymentAmounts[eligibleCount] = payment;
                    totalPaymentAmount += payment;
                    eligibleCount++;
                }
            }
        }
        
        // Second pass: batch update state
        totalReleased += totalPaymentAmount;
        
        // Third pass: execute transfers and emit events (checks-effects-interactions pattern)
        for (uint256 i = 0; i < eligibleCount; i++) {
            address payee = eligiblePayees[i];
            uint256 payment = paymentAmounts[i];
            
            PayeeInfo storage payeeInfo = payees[payee];
            payeeInfo.totalReleased += payment;
            
            // Emit event before external call to prevent reentrancy
            emit PaymentReleased(payee, payment);
            
            SafeTransfer.safeTransferETH(payable(payee), payment);
        }
    }

    /**
     * @dev Release ERC20 token payments to all payees
     * @param token The ERC20 token address
     */
    function releaseAllERC20(IERC20 token) 
        external 
        nonReentrant 
        whenNotPaused 
    {
        releaseAllERC20Paginated(token, 0, MAX_PAYEES_PER_OPERATION);
    }

    /**
     * @dev Release ERC20 token payments to payees with pagination
     * @param token The ERC20 token address
     * @param offset Starting index
     * @param limit Maximum number of payees to process
     */
    function releaseAllERC20Paginated(IERC20 token, uint256 offset, uint256 limit) 
        public 
        nonReentrant 
        whenNotPaused 
        operationLimit(limit)
    {
        uint256 end = offset + limit;
        if (end > payeeAddresses.length) {
            end = payeeAddresses.length;
        }
        
        // OPTIMIZATION: Cache all necessary data to eliminate external calls in loop
        uint256 cachedTokenBalance = token.balanceOf(address(this));
        uint256 cachedTotalReleased = totalReleasedERC20[address(token)];
        uint256 cachedTotalShares = totalShares;
        
        // Pre-calculate all pending payments to avoid external calls in loop
        uint256[] memory pendingPayments = new uint256[](end - offset);
        address[] memory eligiblePayees = new address[](end - offset);
        uint256 eligibleCount = 0;
        
        for (uint256 i = offset; i < end; i++) {
            address payee = payeeAddresses[i];
            if (payeeStatus[payee] && cachedTotalShares > 0) {
                PayeeInfo memory payeeInfo = payees[payee];
                uint256 totalReceived = cachedTokenBalance + cachedTotalReleased;
                uint256 totalPayment = (totalReceived * payeeInfo.shares) / cachedTotalShares;
                uint256 pendingPayment = totalPayment - releasedERC20[address(token)][payee];
                
                if (pendingPayment > 0) {
                    pendingPayments[eligibleCount] = pendingPayment;
                    eligiblePayees[eligibleCount] = payee;
                    eligibleCount++;
                }
            }
        }
        
        // Execute releases without external calls in loop
        for (uint256 i = 0; i < eligibleCount; i++) {
            _releaseERC20Direct(token, eligiblePayees[i], pendingPayments[i]);
        }
    }

    /**
     * @dev Internal function to release payment to a payee
     * @param account The payee address
     */
    function _release(address payable account) internal {
        if (!payeeStatus[account]) {
            revert PayeeNotFound();
        }

        uint256 payment = getPendingPayment(account);
        if (payment <= 0) {
            revert NoSharesToRelease();
        }

        PayeeInfo storage payeeInfo = payees[account];
        payeeInfo.totalReleased += payment;
        totalReleased += payment;

        // Emit event before external call to prevent reentrancy issues
        emit PaymentReleased(account, payment);

        SafeTransfer.safeTransferETH(account, payment);
    }

    /**
     * @dev Internal function to release payment to a payee that has been removed
     * @param account The payee address
     * @param payment The payment amount to release
     */
    function _releaseForRemovedPayee(address payable account, uint256 payment) internal {
        if (payment <= 0) {
            return;
        }

        totalReleased += payment;
        SafeTransfer.safeTransferETH(account, payment);
        emit PaymentReleased(account, payment);
    }

    /**
     * @dev Internal function to release ERC20 token payment directly (optimized)
     * @param token The ERC20 token address
     * @param account The payee address
     * @param payment The payment amount
     */
    function _releaseERC20Direct(IERC20 token, address account, uint256 payment) internal {
        if (payment <= 0) {
            return;
        }

        releasedERC20[address(token)][account] += payment;
        totalReleasedERC20[address(token)] += payment;

        token.safeTransfer(account, payment);

        emit ERC20PaymentReleased(address(token), account, payment);
    }

    /**
     * @dev Internal function to release ERC20 token payment to a payee
     * @param token The ERC20 token address
     * @param account The payee address
     */
    function _releaseERC20(IERC20 token, address account) internal {
        if (!payeeStatus[account]) {
            revert PayeeNotFound();
        }

        uint256 payment = getPendingPaymentERC20(token, account);
        if (payment <= 0) {
            revert NoSharesToRelease();
        }

        releasedERC20[address(token)][account] += payment;
        totalReleasedERC20[address(token)] += payment;

        token.safeTransfer(account, payment);

        emit ERC20PaymentReleased(address(token), account, payment);
    }

    /**
     * @dev Get payee information
     * @param account The payee address
     * @return PayeeInfo struct containing account details
     */
    function getPayeeInfo(address account) 
        external 
        view 
        override 
        returns (PayeeInfo memory) 
    {
        return payees[account];
    }

    /**
     * @dev Get total shares across all payees
     * @return The total number of shares
     */
    function getTotalShares() external view override returns (uint256) {
        return totalShares;
    }

    /**
     * @dev Get total amount released to all payees
     * @return The total amount released
     */
    function getTotalReleased() external view override returns (uint256) {
        return totalReleased;
    }

    /**
     * @dev Get pending payment for a specific payee
     * @param account The payee address
     * @return The pending payment amount
     */
    function getPendingPayment(address account) 
        public 
        view 
        override 
        returns (uint256) 
    {
        if (!payeeStatus[account] || totalShares == 0) {
            return 0;
        }

        PayeeInfo memory payeeInfo = payees[account];
        uint256 totalReceived = address(this).balance + totalReleased;
        uint256 totalPayment = (totalReceived * payeeInfo.shares) / totalShares;
        
        return totalPayment - payeeInfo.totalReleased;
    }

    /**
     * @dev Get pending ERC20 token payment for a specific payee
     * @param token The ERC20 token address
     * @param account The payee address
     * @return The pending payment amount
     */
    function getPendingPaymentERC20(IERC20 token, address account) 
        public 
        view 
        returns (uint256) 
    {
        if (!payeeStatus[account] || totalShares == 0) {
            return 0;
        }

        PayeeInfo memory payeeInfo = payees[account];
        uint256 totalReceived = token.balanceOf(address(this)) + totalReleasedERC20[address(token)];
        uint256 totalPayment = (totalReceived * payeeInfo.shares) / totalShares;
        
        return totalPayment - releasedERC20[address(token)][account];
    }


    /**
     * @dev Get total pending payments for all payees (with gas limit)
     * @return The total pending payment amount
     */
    function getTotalPendingPayments() 
        external 
        view 
        override 
        returns (uint256) 
    {
        return getTotalPendingPaymentsPaginated(0, MAX_PAYEES_PER_OPERATION);
    }

    /**
     * @dev Get total pending payments with pagination
     * @param offset Starting index
     * @param limit Maximum number of payees to check
     * @return The total pending payment amount
     */
    function getTotalPendingPaymentsPaginated(uint256 offset, uint256 limit) 
        public 
        view 
        operationLimit(limit)
        returns (uint256) 
    {
        uint256 totalPending = 0;
        uint256 end = offset + limit;
        if (end > payeeAddresses.length) {
            end = payeeAddresses.length;
        }
        
        for (uint256 i = offset; i < end; i++) {
            totalPending += getPendingPayment(payeeAddresses[i]);
        }
        return totalPending;
    }

    /**
     * @dev Check if an address is a payee
     * @param account The address to check
     * @return True if the address is a payee
     */
    function isPayee(address account) external view override returns (bool) {
        return payeeStatus[account];
    }

    /**
     * @dev Get the number of payees
     * @return The number of payees
     */
    function getPayeeCount() external view override returns (uint256) {
        return payeeCount;
    }

    /**
     * @dev Get payee address at a specific index
     * @param index The index of the payee
     * @return The payee address
     */
    function getPayeeAtIndex(uint256 index) 
        external 
        view 
        override 
        returns (address) 
    {
        if (index >= payeeAddresses.length) {
            revert InvalidAddress();
        }
        return payeeAddresses[index];
    }

    /**
     * @dev Get all payee addresses
     * @return Array of all payee addresses
     */
    function getAllPayees() external view returns (address[] memory) {
        return payeeAddresses;
    }

    /**
     * @dev Get emergency withdraw status
     * @return requested Whether emergency withdraw is requested
     * @return requestTime When the request was made
     * @return canExecute Whether the emergency withdraw can be executed now
     */
    function getEmergencyWithdrawStatus() external view returns (bool requested, uint256 requestTime, bool canExecute) {
        requested = emergencyWithdrawRequested;
        requestTime = emergencyWithdrawRequestTime;
        canExecute = emergencyWithdrawRequested && 
                    block.number >= emergencyWithdrawRequestTime + emergencyWithdrawDelayBlocks;
    }

    /**
     * @dev Get security constants
     * @return maxPayees Maximum number of payees allowed
     * @return maxPayeesPerOperation Maximum payees per batch operation
     * @return currentEmergencyWithdrawDelay Current delay for emergency withdraw
     * @return minEmergencyWithdrawDelay Minimum delay for emergency withdraw
     * @return maxEmergencyWithdrawDelay Maximum delay for emergency withdraw
     */
    function getSecurityConstants() external view returns (uint256 maxPayees, uint256 maxPayeesPerOperation, uint256 currentEmergencyWithdrawDelay, uint256 minEmergencyWithdrawDelay, uint256 maxEmergencyWithdrawDelay) {
        return (MAX_PAYEES, MAX_PAYEES_PER_OPERATION, emergencyWithdrawDelay, MIN_EMERGENCY_WITHDRAW_DELAY, MAX_EMERGENCY_WITHDRAW_DELAY);
    }

    /**
     * @dev Get payment splitter statistics (with gas limit)
     * @return totalSharesAmount The total shares
     * @return totalReleasedAmount The total amount released
     * @return totalPendingAmount The total pending payments
     * @return payeeCountValue The number of payees
     * @return contractBalanceValue The current contract balance
     */
    function getPaymentSplitterStats() 
        external 
        view 
        returns (
            uint256 totalSharesAmount,
            uint256 totalReleasedAmount,
            uint256 totalPendingAmount,
            uint256 payeeCountValue,
            uint256 contractBalanceValue
        ) 
    {
        uint256 totalPendingPayments = getTotalPendingPaymentsPaginated(0, MAX_PAYEES_PER_OPERATION);

        return (
            totalShares,
            totalReleased,
            totalPendingPayments,
            payeeCount,
            address(this).balance
        );
    }

    /**
     * @dev Pause the contract (only owner)
     */
    function pause() external onlyOwner {
        _pause();
    }

    /**
     * @dev Unpause the contract (only owner)
     */
    function unpause() external onlyOwner {
        _unpause();
    }

    /**
     * @dev Request emergency withdraw (only owner)
     * @notice This starts a 7-day delay before emergency withdraw can be executed
     */
    function requestEmergencyWithdraw() external onlyOwner {
        if (emergencyWithdrawRequested) {
            revert EmergencyWithdrawAlreadyRequested();
        }
        
        emergencyWithdrawRequested = true;
        emergencyWithdrawRequestTime = block.number;
        
        emit EmergencyWithdrawRequested(block.number);
    }

    /**
     * @dev Execute emergency withdraw (only owner)
     * @notice This can only be called after the configured delay from the request
     */
    function executeEmergencyWithdraw() external onlyOwner nonReentrant {
        if (!emergencyWithdrawRequested) {
            revert EmergencyWithdrawNotRequested();
        }
        
        if (block.number < emergencyWithdrawRequestTime + emergencyWithdrawDelayBlocks) {
            revert EmergencyWithdrawDelayNotMet();
        }
        
        uint256 amount = address(this).balance;
        
        // Reset the emergency withdraw state first (checks-effects-interactions pattern)
        emergencyWithdrawRequested = false;
        emergencyWithdrawRequestTime = 0;
        
        if (amount > 0) {
            SafeTransfer.safeTransferETH(payable(owner()), amount);
        }
        
        emit EmergencyWithdrawExecuted(amount, block.number);
    }

    /**
     * @dev Cancel emergency withdraw request (only owner)
     */
    function cancelEmergencyWithdraw() external onlyOwner {
        if (!emergencyWithdrawRequested) {
            revert EmergencyWithdrawNotRequested();
        }
        
        emergencyWithdrawRequested = false;
        emergencyWithdrawRequestTime = 0;
        
        emit EmergencyWithdrawCancelled(block.number);
    }

    /**
     * @dev Set emergency withdraw delay (only owner)
     * @param newDelay The new delay in seconds
     */
    function setEmergencyWithdrawDelay(uint256 newDelay) external onlyOwner {
        if (newDelay < MIN_EMERGENCY_WITHDRAW_DELAY || newDelay > MAX_EMERGENCY_WITHDRAW_DELAY) {
            revert InvalidShares(); // Reusing error for invalid delay
        }
        
        uint256 oldDelay = emergencyWithdrawDelay;
        emergencyWithdrawDelay = newDelay;
        
        emit EmergencyWithdrawDelayUpdated(oldDelay, newDelay);
    }

    /**
     * @dev Receive function to accept ETH payments
     */
    receive() external payable override {
        emit PaymentReceived(msg.sender, msg.value);
    }

    /**
     * @dev Fallback function to accept ETH payments
     */
    fallback() external payable {
        emit PaymentReceived(msg.sender, msg.value);
    }
}
