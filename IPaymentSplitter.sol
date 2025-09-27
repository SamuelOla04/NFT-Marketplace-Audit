// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title IPaymentSplitter
 * @dev Interface for the Payment Splitter contract handling royalty distribution
 */
interface IPaymentSplitter {
    // Events
    event PaymentReceived(address indexed from, uint256 amount);
    event PaymentReleased(address indexed to, uint256 amount);
    event PayeeAdded(address indexed account, uint256 shares);
    event PayeeRemoved(address indexed account);
    event SharesUpdated(address indexed account, uint256 oldShares, uint256 newShares);
    event EmergencyWithdrawRequested(uint256 timestamp);
    event EmergencyWithdrawExecuted(uint256 amount, uint256 timestamp);
    event EmergencyWithdrawCancelled(uint256 timestamp);
    event EmergencyWithdrawDelayUpdated(uint256 oldDelay, uint256 newDelay);
    event ERC20PaymentReleased(address indexed token, address indexed to, uint256 amount);

    // Structs
    struct PayeeInfo {
        address account;
        uint256 shares;
        uint256 totalReleased;
    }

    // Functions
    function addPayee(address account, uint256 shares) external;

    function removePayee(address account) external;

    function updateShares(address account, uint256 newShares) external;

    function release(address payable account) external;

    function releaseAll() external;

    function releaseAllPaginated(uint256 offset, uint256 limit) external;

    function releaseERC20(IERC20 token, address account) external;

    function releaseAllERC20(IERC20 token) external;

    function releaseAllERC20Paginated(IERC20 token, uint256 offset, uint256 limit) external;

    function getPayeeInfo(address account) external view returns (PayeeInfo memory);

    function getTotalShares() external view returns (uint256);

    function getTotalReleased() external view returns (uint256);

    function getPendingPayment(address account) external view returns (uint256);

    function getTotalPendingPayments() external view returns (uint256);

    function getTotalPendingPaymentsPaginated(uint256 offset, uint256 limit) external view returns (uint256);

    function getPendingPaymentERC20(IERC20 token, address account) external view returns (uint256);

    function isPayee(address account) external view returns (bool);

    function getPayeeCount() external view returns (uint256);

    function getPayeeAtIndex(uint256 index) external view returns (address);

    function getAllPayees() external view returns (address[] memory);

    function getEmergencyWithdrawStatus() external view returns (bool requested, uint256 requestTime, bool canExecute);

    function getSecurityConstants() external view returns (uint256 maxPayees, uint256 maxPayeesPerOperation, uint256 currentEmergencyWithdrawDelay, uint256 minEmergencyWithdrawDelay, uint256 maxEmergencyWithdrawDelay);

    function requestEmergencyWithdraw() external;

    function executeEmergencyWithdraw() external;

    function cancelEmergencyWithdraw() external;

    function setEmergencyWithdrawDelay(uint256 newDelay) external;

    // Receive function for ETH payments
    receive() external payable;
}
