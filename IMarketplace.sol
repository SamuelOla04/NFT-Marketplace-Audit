// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * @title IMarketplace
 * @dev Interface for the NFT Marketplace contract
 */
interface IMarketplace {
    // Events
    event ItemListed(
        address indexed seller,
        address indexed nftContract,
        uint256 indexed tokenId,
        uint256 price,
        uint256 listingId
    );
    
    event ItemSold(
        address indexed buyer,
        address indexed seller,
        address indexed nftContract,
        uint256 tokenId,
        uint256 price,
        uint256 listingId
    );
    
    event ItemDelisted(
        address indexed seller,
        address indexed nftContract,
        uint256 indexed tokenId,
        uint256 listingId
    );
    
    event PriceUpdated(
        address indexed seller,
        address indexed nftContract,
        uint256 indexed tokenId,
        uint256 oldPrice,
        uint256 newPrice,
        uint256 listingId
    );
    
    event PaymentReceived(
        address indexed from,
        uint256 amount
    );
    
    event MarketplaceFeeUpdated(
        uint256 oldFee,
        uint256 newFee
    );
    
    event PriceUpdateDelayed(
        address indexed seller,
        uint256 indexed listingId,
        uint256 newPrice,
        uint256 delayTime
    );
    
    event MEVProtectionTriggered(
        address indexed buyer,
        uint256 indexed listingId,
        bytes32 purchaseHash
    );
    
    event PriceCommitCreated(
        address indexed seller,
        uint256 indexed listingId,
        bytes32 commitHash,
        uint256 timestamp
    );
    
    event PriceUpdateRevealed(
        address indexed seller,
        uint256 indexed listingId,
        uint256 newPrice,
        uint256 nonce,
        uint256 timestamp
    );
    
    event PurchaseCommitCreated(
        address indexed buyer,
        uint256 indexed listingId,
        uint256 maxPrice,
        bytes32 commitHash,
        uint256 timestamp
    );
    
    event PurchaseRevealed(
        address indexed buyer,
        uint256 indexed listingId,
        uint256 price,
        uint256 nonce,
        uint256 timestamp
    );
    
    event GasUsageRecorded(
        address indexed user,
        uint256 gasUsed,
        uint256 timestamp
    );

    // Structs
    struct Listing {
        address seller;
        address nftContract;
        uint256 tokenId;
        uint256 price;
        bool isActive;
        uint256 listingTime;
    }
    
    struct CommitData {
        address committer;
        uint256 listingId;
        uint256 commitTime;
        uint256 blockNumber;
        bytes32 commitHash;
        bool revealed;
    }
    
    struct PurchaseCommit {
        address buyer;
        uint256 listingId;
        uint256 commitTime;
        uint256 blockNumber;
        uint256 maxPrice;
        bytes32 commitHash;
        bool revealed;
    }

    // Functions
    function listItem(
        address nftContract,
        uint256 tokenId,
        uint256 price
    ) external;

    function buyItem(uint256 listingId) external payable;

    function delistItem(uint256 listingId) external;

    function updatePrice(uint256 listingId, uint256 newPrice) external;

    function commitPriceUpdate(uint256 listingId, bytes32 commitHash) external;

    function revealPriceUpdate(uint256 listingId, uint256 newPrice, uint256 nonce) external;

    function commitPurchase(uint256 listingId, uint256 maxPrice, bytes32 commitHash) external payable;

    function revealPurchase(uint256 listingId, uint256 nonce) external payable;

    function getListing(uint256 listingId) external view returns (Listing memory);

    function getActiveListings() external view returns (Listing[] memory);

    function getActiveListingsPaginated(uint256 offset, uint256 limit) external view returns (Listing[] memory);

    function getListingsBySeller(address seller) external view returns (Listing[] memory);

    function getListingsBySellerPaginated(address seller, uint256 offset, uint256 limit) external view returns (Listing[] memory);

    function getListingsByNFT(address nftContract, uint256 tokenId) external view returns (Listing[] memory);

    function getListingsByNFTPaginated(address nftContract, uint256 tokenId, uint256 offset, uint256 limit) external view returns (Listing[] memory);

    function getTotalListings() external view returns (uint256);

    function getMarketplaceFee() external view returns (uint256);

    function setMarketplaceFee(uint256 _fee) external;

    function withdrawFees() external;

    function getContractBalance() external view returns (uint256);

    function listingExists(uint256 listingId) external view returns (bool);

    function isListingActive(uint256 listingId) external view returns (bool);

    function getActiveListingCount() external view returns (uint256);

    function getUserGasUsage(address user) external view returns (uint256);

    function getGasStatistics() external view returns (uint256 totalGasUsed, uint256 averageGasPerTransaction, uint256 totalTransactions);

    function getPriceCommit(uint256 listingId, address seller) external view returns (CommitData memory);

    function getPurchaseCommit(uint256 listingId, address buyer) external view returns (PurchaseCommit memory);
}
