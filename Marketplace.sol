// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "./interfaces/IMarketplace.sol";
import "./utils/SafeTransfer.sol";

/**
 * @title Marketplace
 * @dev Core contract for listing, buying, and selling NFTs
 * @notice This contract handles NFT marketplace operations with fee collection and royalty distribution
 */
contract Marketplace is IMarketplace, ReentrancyGuard, Ownable, Pausable {
    using SafeTransfer for address;

    // State variables
    uint256 public marketplaceFee; // Fee in basis points (100 = 1%)
    uint256 public totalListings;
    uint256 public totalVolume;
    uint256 public totalFees;
    
    // Mapping from listing ID to Listing struct
    mapping(uint256 => Listing) public listings;
    
    // Mapping from seller to their listing IDs
    mapping(address => uint256[]) public sellerListings;
    
    // Mapping from NFT contract + token ID to listing IDs
    mapping(address => mapping(uint256 => uint256[])) public nftListings;
    
    // Array of all active listing IDs
    uint256[] public activeListingIds;
    
    // Mapping to track if a listing ID is in the active list
    mapping(uint256 => bool) public isActiveListing;
    
    // Payment splitter contract for royalty distribution
    address public paymentSplitter;
    
    // Front-running protection: track last price update time
    mapping(uint256 => uint256) public lastPriceUpdate;
    
    // MEV protection: track pending purchases
    mapping(bytes32 => bool) public pendingPurchases;
    
    // Commit-reveal scheme for price updates
    mapping(bytes32 => CommitData) public priceCommits;
    
    // Commit-reveal scheme for purchases
    mapping(bytes32 => PurchaseCommit) public purchaseCommits;
    
    // Gas monitoring
    mapping(address => uint256) public userGasUsage;
    uint256 public totalGasUsed;
    uint256 public averageGasPerTransaction;

    // Constants
    uint256 public constant MAX_FEE = 1000; // 10% maximum fee
    uint256 public constant BASIS_POINTS = 10000; // 100% in basis points
    uint256 public constant PRICE_UPDATE_DELAY = 1 hours; // Minimum delay between price updates (deprecated)
    uint256 public constant PRICE_UPDATE_DELAY_BLOCKS = 300; // ~1 hour at 12s block time
    uint256 public constant MAX_PRICE_INCREASE = 1000; // 10% maximum price increase per update
    uint256 public constant MAX_LISTINGS_PER_QUERY = 100; // Maximum listings per query to prevent DoS
    uint256 public constant COMMIT_REVEAL_DELAY = 2 hours; // Delay between commit and reveal (deprecated)
    uint256 public constant COMMIT_REVEAL_DELAY_BLOCKS = 600; // ~2 hours at 12s block time
    uint256 public constant COMMIT_EXPIRE_BLOCKS = 7200; // ~24 hours at 12s block time
    uint256 public constant MAX_GAS_PRICE = 100 gwei; // Maximum gas price for MEV protection
    uint256 public constant MIN_BLOCK_DELAY = 2; // Minimum blocks between commit and reveal

    // Structs for commit-reveal schemes are defined in IMarketplace interface

    // Custom errors
    error InvalidPrice();
    error ListingNotFound();
    error ListingNotActive();
    error NotSeller();
    error NotNFTOwner();
    error InsufficientPayment();
    error TransferFailed();
    error InvalidAddress();
    error FeeTooHigh();
    error AlreadyListed();
    error NotApproved();
    error FunctionNotFound();
    error ContractPaused();
    error PriceUpdateTooSoon();
    error PriceIncreaseTooHigh();
    error QueryLimitExceeded();
    error PurchaseAlreadyPending();
    error CommitNotFound();
    error CommitNotReady();
    error InvalidCommitHash();
    error GasPriceTooHigh();
    error BlockDelayNotMet();
    error CommitExpired();

    // Modifiers
    modifier onlySeller(uint256 listingId) {
        if (listings[listingId].seller != msg.sender) {
            revert NotSeller();
        }
        _;
    }

    modifier validListing(uint256 listingId) {
        if (listings[listingId].seller == address(0)) {
            revert ListingNotFound();
        }
        _;
    }

    modifier listingActive(uint256 listingId) {
        if (!listings[listingId].isActive) {
            revert ListingNotActive();
        }
        _;
    }

    modifier gasPriceCheck() {
        if (tx.gasprice > MAX_GAS_PRICE) {
            revert GasPriceTooHigh();
        }
        _;
    }

    constructor(uint256 _marketplaceFee, address _paymentSplitter) {
        if (_marketplaceFee > MAX_FEE) {
            revert FeeTooHigh();
        }
        if (_paymentSplitter == address(0)) {
            revert InvalidAddress();
        }
        
        marketplaceFee = _marketplaceFee;
        paymentSplitter = _paymentSplitter;
    }

    /**
     * @dev List an NFT for sale
     * @param nftContract The NFT contract address
     * @param tokenId The token ID to list
     * @param price The price in wei
     */
    function listItem(
        address nftContract,
        uint256 tokenId,
        uint256 price
    ) external override whenNotPaused nonReentrant {
        _validateListingInputs(nftContract, tokenId, price);
        _validateNFTOwnership(nftContract, tokenId);
        _validateNFTApproval(nftContract, tokenId);

        // Check if already listed
        uint256[] memory existingListings = nftListings[nftContract][tokenId];
        for (uint256 i = 0; i < existingListings.length; i++) {
            if (listings[existingListings[i]].isActive) {
                revert AlreadyListed();
            }
        }

        // Create new listing
        uint256 listingId = totalListings + 1;
        totalListings = listingId;

        listings[listingId] = Listing({
            seller: msg.sender,
            nftContract: nftContract,
            tokenId: tokenId,
            price: price,
            isActive: true,
            listingTime: block.timestamp
        });

        // Update mappings
        sellerListings[msg.sender].push(listingId);
        nftListings[nftContract][tokenId].push(listingId);
        activeListingIds.push(listingId);
        isActiveListing[listingId] = true;
        lastPriceUpdate[listingId] = block.timestamp;

        emit ItemListed(msg.sender, nftContract, tokenId, price, listingId);
    }

    /**
     * @dev Buy an NFT from a listing
     * @param listingId The ID of the listing to buy
     */
    function buyItem(uint256 listingId) 
        external 
        payable 
        override 
        whenNotPaused 
        nonReentrant 
        validListing(listingId) 
        listingActive(listingId) 
        gasPriceCheck()
    {
        uint256 gasStart = gasleft();
        
        Listing storage listing = listings[listingId];
        
        // FIXED: Verify seller still owns the NFT with safe call
        try IERC721(listing.nftContract).ownerOf(listing.tokenId) returns (address nftOwner) {
            if (nftOwner != listing.seller) {
                revert NotNFTOwner();
            }
        } catch {
            revert NotNFTOwner();
        }
        
        if (msg.value < listing.price) {
            revert InsufficientPayment();
        }

        // MEV protection: check for pending purchase - FIXED: Use block.number instead of timestamp
        bytes32 purchaseHash = keccak256(abi.encodePacked(listingId, msg.sender, block.number));
        if (pendingPurchases[purchaseHash]) {
            revert PurchaseAlreadyPending();
        }
        pendingPurchases[purchaseHash] = true;

        // Calculate fees
        uint256 feeAmount = (listing.price * marketplaceFee) / BASIS_POINTS;
        uint256 sellerAmount = listing.price - feeAmount;

        // Update all state variables first (checks-effects-interactions pattern)
        totalVolume += listing.price;
        totalFees += feeAmount;
        listing.isActive = false;
        isActiveListing[listingId] = false;
        
        // Gas monitoring - FIXED: Prevent division by zero
        uint256 gasUsed = gasStart - gasleft();
        userGasUsage[msg.sender] += gasUsed;
        totalGasUsed += gasUsed;
        if (totalListings > 0) {
            averageGasPerTransaction = totalGasUsed / totalListings;
        }

        // Transfer NFT to buyer
        SafeTransfer.safeTransferNFT(
            listing.nftContract,
            listing.seller,
            msg.sender,
            listing.tokenId
        );

        // Transfer payment to seller
        SafeTransfer.safeTransferETH(payable(listing.seller), sellerAmount);

        // Transfer fees to payment splitter
        if (feeAmount > 0) {
            SafeTransfer.safeTransferETH(payable(paymentSplitter), feeAmount);
        }

        // Refund excess payment
        if (msg.value > listing.price) {
            SafeTransfer.safeTransferETH(payable(msg.sender), msg.value - listing.price);
        }

        emit ItemSold(
            msg.sender,
            listing.seller,
            listing.nftContract,
            listing.tokenId,
            listing.price,
            listingId
        );
        
        // Emit MEV protection event
        emit MEVProtectionTriggered(
            msg.sender,
            listingId,
            purchaseHash
        );
        
        emit GasUsageRecorded(msg.sender, gasUsed, block.timestamp);
    }

    /**
     * @dev Remove an NFT from listing
     * @param listingId The ID of the listing to delist
     */
    function delistItem(uint256 listingId) 
        external 
        override 
        whenNotPaused 
        onlySeller(listingId) 
        validListing(listingId) 
        listingActive(listingId) 
    {
        Listing storage listing = listings[listingId];
        
        // Mark listing as inactive
        listing.isActive = false;
        isActiveListing[listingId] = false;

        emit ItemDelisted(
            listing.seller,
            listing.nftContract,
            listing.tokenId,
            listingId
        );
    }

    /**
     * @dev Commit a price update (commit-reveal scheme)
     * @param listingId The ID of the listing to update
     * @param commitHash The hash of the new price + nonce
     */
    function commitPriceUpdate(uint256 listingId, bytes32 commitHash) 
        external 
        whenNotPaused 
        onlySeller(listingId) 
        validListing(listingId) 
        listingActive(listingId) 
        gasPriceCheck()
    {
        // Check if there's already a pending commit
        bytes32 existingCommit = keccak256(abi.encodePacked(listingId, msg.sender));
        if (priceCommits[existingCommit].committer != address(0)) {
            revert CommitNotFound();
        }

        priceCommits[existingCommit] = CommitData({
            committer: msg.sender,
            listingId: listingId,
            commitTime: block.timestamp,
            blockNumber: block.number,
            commitHash: commitHash,
            revealed: false
        });

        emit PriceCommitCreated(msg.sender, listingId, commitHash, block.timestamp);
    }

    /**
     * @dev Reveal and execute a price update
     * @param listingId The ID of the listing to update
     * @param newPrice The new price in wei
     * @param nonce The nonce used in the commit
     */
    function revealPriceUpdate(uint256 listingId, uint256 newPrice, uint256 nonce) 
        external 
        whenNotPaused 
        onlySeller(listingId) 
        validListing(listingId) 
        listingActive(listingId) 
    {
        bytes32 commitKey = keccak256(abi.encodePacked(listingId, msg.sender));
        CommitData storage commit = priceCommits[commitKey];
        
        if (commit.committer == address(0)) {
            revert CommitNotFound();
        }
        
        if (commit.revealed) {
            revert CommitNotFound();
        }

        // Verify commit hash - FIXED: Compare with the stored commit hash
        bytes32 expectedHash = keccak256(abi.encodePacked(newPrice, nonce, msg.sender));
        if (commit.commitHash != expectedHash) {
            revert InvalidCommitHash();
        }

        // Check timing constraints - using block.number for better security
        if (block.number < commit.commitTime + COMMIT_REVEAL_DELAY_BLOCKS) {
            revert CommitNotReady();
        }
        
        if (block.number < commit.blockNumber + MIN_BLOCK_DELAY) {
            revert BlockDelayNotMet();
        }

        // Check if commit has expired (24 hours) - using block.number
        if (block.number > commit.commitTime + COMMIT_EXPIRE_BLOCKS) {
            revert CommitExpired();
        }

        if (newPrice == 0) {
            revert InvalidPrice();
        }

        Listing storage listing = listings[listingId];
        uint256 oldPrice = listing.price;
        
        // MEV protection: limit price increase
        if (newPrice > oldPrice) {
            uint256 maxAllowedPrice = oldPrice + (oldPrice * MAX_PRICE_INCREASE) / BASIS_POINTS;
            if (newPrice > maxAllowedPrice) {
                revert PriceIncreaseTooHigh();
            }
        }
        
        listing.price = newPrice;
        lastPriceUpdate[listingId] = block.timestamp;
        commit.revealed = true;

        emit PriceUpdated(
            listing.seller,
            listing.nftContract,
            listing.tokenId,
            oldPrice,
            newPrice,
            listingId
        );
        
        emit PriceUpdateRevealed(
            listing.seller,
            listingId,
            newPrice,
            nonce,
            block.timestamp
        );
    }

    /**
     * @dev Update the price of a listing (legacy function for backward compatibility)
     * @param listingId The ID of the listing to update
     * @param newPrice The new price in wei
     */
    function updatePrice(uint256 listingId, uint256 newPrice) 
        external 
        override 
        whenNotPaused 
        onlySeller(listingId) 
        validListing(listingId) 
        listingActive(listingId) 
        gasPriceCheck()
    {
        if (newPrice == 0) {
            revert InvalidPrice();
        }

        // Front-running protection: check block delay (more secure than timestamp)
        if (block.number < lastPriceUpdate[listingId] + PRICE_UPDATE_DELAY_BLOCKS) {
            revert PriceUpdateTooSoon();
        }

        Listing storage listing = listings[listingId];
        uint256 oldPrice = listing.price;
        
        // MEV protection: limit price increase
        if (newPrice > oldPrice) {
            uint256 maxAllowedPrice = oldPrice + (oldPrice * MAX_PRICE_INCREASE) / BASIS_POINTS;
            if (newPrice > maxAllowedPrice) {
                revert PriceIncreaseTooHigh();
            }
        }
        
        listing.price = newPrice;
        lastPriceUpdate[listingId] = block.number;

        emit PriceUpdated(
            listing.seller,
            listing.nftContract,
            listing.tokenId,
            oldPrice,
            newPrice,
            listingId
        );
        
        // Emit additional event for front-running protection
        emit PriceUpdateDelayed(
            listing.seller,
            listingId,
            newPrice,
            block.number
        );
    }

    /**
     * @dev Commit a purchase (commit-reveal scheme)
     * @param listingId The ID of the listing to buy
     * @param maxPrice The maximum price willing to pay
     * @param commitHash The hash of the purchase details + nonce
     */
    function commitPurchase(uint256 listingId, uint256 maxPrice, bytes32 commitHash) 
        external 
        payable 
        whenNotPaused 
        validListing(listingId) 
        listingActive(listingId) 
        gasPriceCheck()
    {
        Listing storage listing = listings[listingId];
        
        if (maxPrice < listing.price) {
            revert InsufficientPayment();
        }

        bytes32 commitKey = keccak256(abi.encodePacked(listingId, msg.sender));
        if (purchaseCommits[commitKey].buyer != address(0)) {
            revert CommitNotFound();
        }

        purchaseCommits[commitKey] = PurchaseCommit({
            buyer: msg.sender,
            listingId: listingId,
            commitTime: block.timestamp,
            blockNumber: block.number,
            maxPrice: maxPrice,
            commitHash: commitHash,
            revealed: false
        });

        emit PurchaseCommitCreated(msg.sender, listingId, maxPrice, commitHash, block.timestamp);
    }

    /**
     * @dev Reveal and execute a purchase
     * @param listingId The ID of the listing to buy
     * @param nonce The nonce used in the commit
     */
    function revealPurchase(uint256 listingId, uint256 nonce) 
        external 
        payable 
        whenNotPaused 
        nonReentrant 
        validListing(listingId) 
        listingActive(listingId) 
    {
        uint256 gasStart = gasleft();
        
        // Validate commit and timing
        _validateRevealCommit(listingId, nonce);
        
        // Get listing and validate ownership
        Listing storage listing = listings[listingId];
        _validateNFTOwnership(listing.nftContract, listing.tokenId);
        
        // Validate payment
        if (msg.value < listing.price) {
            revert InsufficientPayment();
        }

        // Calculate fees and update state
        (uint256 feeAmount, uint256 sellerAmount) = _calculateFeesAndUpdateState(listingId, listing.price);
        
        // Update gas monitoring
        _updateGasMonitoring(gasStart);

        // Execute transfers
        _executeRevealTransfers(listing, feeAmount, sellerAmount);

        // Emit events
        _emitRevealEvents(listingId, listing, nonce);
    }

    /**
     * @dev Get a specific listing by ID
     * @param listingId The ID of the listing
     * @return The listing struct
     */
    function getListing(uint256 listingId) 
        external 
        view 
        override 
        returns (Listing memory) 
    {
        return listings[listingId];
    }

    /**
     * @dev Get all active listings
     * @return Array of active listings
     */
    function getActiveListings() 
        external 
        view 
        override 
        returns (Listing[] memory) 
    {
        return getActiveListingsPaginated(0, MAX_LISTINGS_PER_QUERY);
    }

    /**
     * @dev Get active listings with pagination
     * @param offset Starting index
     * @param limit Maximum number of listings to return
     * @return Array of active listings
     */
    function getActiveListingsPaginated(uint256 offset, uint256 limit) 
        public 
        view 
        returns (Listing[] memory) 
    {
        if (limit > MAX_LISTINGS_PER_QUERY) {
            revert QueryLimitExceeded();
        }

        uint256 activeCount = 0;
        uint256 totalProcessed = 0;
        
        // First pass: count active listings in range
        for (uint256 i = offset; i < activeListingIds.length && totalProcessed < limit; i++) {
            if (listings[activeListingIds[i]].isActive) {
                activeCount++;
            }
            totalProcessed++;
        }

        // Second pass: collect active listings
        Listing[] memory activeListings = new Listing[](activeCount);
        uint256 index = 0;
        totalProcessed = 0;
        
        for (uint256 i = offset; i < activeListingIds.length && totalProcessed < limit; i++) {
            if (listings[activeListingIds[i]].isActive) {
                activeListings[index] = listings[activeListingIds[i]];
                index++;
            }
            totalProcessed++;
        }

        return activeListings;
    }

    /**
     * @dev Get all listings by a specific seller
     * @param seller The seller address
     * @return Array of listings by the seller
     */
    function getListingsBySeller(address seller) 
        external 
        view 
        override 
        returns (Listing[] memory) 
    {
        return getListingsBySellerPaginated(seller, 0, MAX_LISTINGS_PER_QUERY);
    }

    /**
     * @dev Get listings by seller with pagination
     * @param seller The seller address
     * @param offset Starting index
     * @param limit Maximum number of listings to return
     * @return Array of listings by the seller
     */
    function getListingsBySellerPaginated(address seller, uint256 offset, uint256 limit) 
        public 
        view 
        returns (Listing[] memory) 
    {
        if (limit > MAX_LISTINGS_PER_QUERY) {
            revert QueryLimitExceeded();
        }

        uint256[] memory sellerListingIds = sellerListings[seller];
        uint256 endIndex = offset + limit;
        if (endIndex > sellerListingIds.length) {
            endIndex = sellerListingIds.length;
        }
        
        uint256 resultLength = endIndex - offset;
        Listing[] memory sellerListingsArray = new Listing[](resultLength);
        
        for (uint256 i = offset; i < endIndex; i++) {
            sellerListingsArray[i - offset] = listings[sellerListingIds[i]];
        }

        return sellerListingsArray;
    }

    /**
     * @dev Get all listings for a specific NFT
     * @param nftContract The NFT contract address
     * @param tokenId The token ID
     * @return Array of listings for the NFT
     */
    function getListingsByNFT(address nftContract, uint256 tokenId) 
        external 
        view 
        override 
        returns (Listing[] memory) 
    {
        return getListingsByNFTPaginated(nftContract, tokenId, 0, MAX_LISTINGS_PER_QUERY);
    }

    /**
     * @dev Get listings for NFT with pagination
     * @param nftContract The NFT contract address
     * @param tokenId The token ID
     * @param offset Starting index
     * @param limit Maximum number of listings to return
     * @return Array of listings for the NFT
     */
    function getListingsByNFTPaginated(address nftContract, uint256 tokenId, uint256 offset, uint256 limit) 
        public 
        view 
        returns (Listing[] memory) 
    {
        if (limit > MAX_LISTINGS_PER_QUERY) {
            revert QueryLimitExceeded();
        }

        uint256[] memory nftListingIds = nftListings[nftContract][tokenId];
        uint256 endIndex = offset + limit;
        if (endIndex > nftListingIds.length) {
            endIndex = nftListingIds.length;
        }
        
        uint256 resultLength = endIndex - offset;
        Listing[] memory nftListingsArray = new Listing[](resultLength);
        
        for (uint256 i = offset; i < endIndex; i++) {
            nftListingsArray[i - offset] = listings[nftListingIds[i]];
        }

        return nftListingsArray;
    }

    /**
     * @dev Get the total number of listings
     * @return The total number of listings
     */
    function getTotalListings() external view override returns (uint256) {
        return totalListings;
    }

    /**
     * @dev Get the current marketplace fee
     * @return The marketplace fee in basis points
     */
    function getMarketplaceFee() external view override returns (uint256) {
        return marketplaceFee;
    }

    /**
     * @dev Set the marketplace fee (only owner)
     * @param newFee The new fee in basis points
     */
    function setMarketplaceFee(uint256 newFee) external override onlyOwner {
        if (newFee > MAX_FEE) {
            revert FeeTooHigh();
        }
        uint256 oldFee = marketplaceFee;
        marketplaceFee = newFee;
        emit MarketplaceFeeUpdated(oldFee, newFee);
    }

    /**
     * @dev Withdraw accumulated fees (only owner)
     */
    function withdrawFees() external override onlyOwner {
        uint256 amount = address(this).balance;
        if (amount > 0) {
            SafeTransfer.safeTransferETH(payable(owner()), amount);
        }
    }

    /**
     * @dev Set the payment splitter contract (only owner)
     * @param newPaymentSplitter The new payment splitter address
     */
    function setPaymentSplitter(address newPaymentSplitter) external onlyOwner {
        if (newPaymentSplitter == address(0)) {
            revert InvalidAddress();
        }
        paymentSplitter = newPaymentSplitter;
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
     * @dev Get marketplace statistics
     * @return totalListingsCount The total number of listings
     * @return totalVolumeAmount The total volume traded
     * @return totalFeesAmount The total fees collected
     * @return activeListingsCount The number of active listings
     */
    function getMarketplaceStats() 
        external 
        view 
        returns (
            uint256 totalListingsCount,
            uint256 totalVolumeAmount,
            uint256 totalFeesAmount,
            uint256 activeListingsCount
        ) 
    {
        // Use a more efficient approach for large datasets
        uint256 activeCount = 0;
        uint256 maxCheck = activeListingIds.length > MAX_LISTINGS_PER_QUERY ? MAX_LISTINGS_PER_QUERY : activeListingIds.length;
        
        for (uint256 i = 0; i < maxCheck; i++) {
            if (listings[activeListingIds[i]].isActive) {
                activeCount++;
            }
        }

        return (totalListings, totalVolume, totalFees, activeCount);
    }

    /**
     * @dev Get the contract's ETH balance
     * @return The contract's ETH balance in wei
     */
    function getContractBalance() external view override returns (uint256) {
        return address(this).balance;
    }

    /**
     * @dev Check if a listing exists
     * @param listingId The ID of the listing to check
     * @return True if the listing exists
     */
    function listingExists(uint256 listingId) external view override returns (bool) {
        // SECURITY: This function does not use block.timestamp - Slither false positive
        return listings[listingId].seller != address(0);
    }

    /**
     * @dev Check if a listing is active
     * @param listingId The ID of the listing to check
     * @return True if the listing is active
     */
    function isListingActive(uint256 listingId) external view override returns (bool) {
        return listings[listingId].isActive;
    }

    /**
     * @dev Get the total number of active listings (with gas limit)
     * @return The number of active listings
     */
    function getActiveListingCount() external view override returns (uint256) {
        uint256 activeCount = 0;
        uint256 maxCheck = activeListingIds.length > MAX_LISTINGS_PER_QUERY ? MAX_LISTINGS_PER_QUERY : activeListingIds.length;
        
        for (uint256 i = 0; i < maxCheck; i++) {
            if (listings[activeListingIds[i]].isActive) {
                activeCount++;
            }
        }
        return activeCount;
    }

    /**
     * @dev Get gas usage statistics for a user
     * @param user The user address
     * @return The total gas used by the user
     */
    function getUserGasUsage(address user) external view override returns (uint256) {
        return userGasUsage[user];
    }

    /**
     * @dev Get overall gas usage statistics
     * @return totalGasUsedValue Total gas used across all transactions
     * @return averageGasPerTransactionValue Average gas per transaction
     * @return totalTransactionsValue Total number of transactions
     */
    function getGasStatistics() external view override returns (uint256 totalGasUsedValue, uint256 averageGasPerTransactionValue, uint256 totalTransactionsValue) {
        return (totalGasUsed, averageGasPerTransaction, totalListings);
    }

    /**
     * @dev Get commit data for a price update
     * @param listingId The listing ID
     * @param seller The seller address
     * @return The commit data
     */
    function getPriceCommit(uint256 listingId, address seller) external view override returns (CommitData memory) {
        bytes32 commitKey = keccak256(abi.encodePacked(listingId, seller));
        return priceCommits[commitKey];
    }

    /**
     * @dev Get commit data for a purchase
     * @param listingId The listing ID
     * @param buyer The buyer address
     * @return The purchase commit data
     */
    function getPurchaseCommit(uint256 listingId, address buyer) external view override returns (PurchaseCommit memory) {
        bytes32 commitKey = keccak256(abi.encodePacked(listingId, buyer));
        return purchaseCommits[commitKey];
    }

    /**
     * @dev Receive function to accept ETH payments
     * @notice This function allows the contract to receive ETH directly
     */
    receive() external payable {
        // Emit event for tracking direct ETH transfers
        emit PaymentReceived(msg.sender, msg.value);
    }

    /**
     * @dev Fallback function to handle calls to non-existent functions
     * @notice This function will revert to prevent accidental ETH transfers
     */
    fallback() external payable {
        revert FunctionNotFound();
    }

    // Helper functions to reduce cyclomatic complexity

    /**
     * @dev Validate listing inputs
     * @param nftContract The NFT contract address
     * @param price The listing price
     */
    function _validateListingInputs(address nftContract, uint256 /* tokenId */, uint256 price) internal pure {
        if (price == 0) {
            revert InvalidPrice();
        }
        if (nftContract == address(0)) {
            revert InvalidAddress();
        }
    }

    /**
     * @dev Validate NFT ownership
     * @param nftContract The NFT contract address
     * @param tokenId The token ID
     */
    function _validateNFTOwnership(address nftContract, uint256 tokenId) internal view {
        try IERC721(nftContract).ownerOf(tokenId) returns (address nftOwner) {
            if (nftOwner != msg.sender) {
                revert NotNFTOwner();
            }
        } catch {
            revert NotNFTOwner();
        }
    }

    /**
     * @dev Validate NFT approval
     * @param nftContract The NFT contract address
     * @param tokenId The token ID
     */
    function _validateNFTApproval(address nftContract, uint256 tokenId) internal view {
        try IERC721(nftContract).getApproved(tokenId) returns (address approved) {
            if (approved != address(this)) {
                try IERC721(nftContract).isApprovedForAll(msg.sender, address(this)) returns (bool isApproved) {
                    if (!isApproved) {
                        revert NotApproved();
                    }
                } catch {
                    revert NotApproved();
                }
            }
        } catch {
            revert NotApproved();
        }
    }

    /**
     * @dev Validate reveal commit and timing constraints
     * @param listingId The listing ID
     * @param nonce The nonce used in commit
     */
    function _validateRevealCommit(uint256 listingId, uint256 nonce) internal view {
        bytes32 commitKey = keccak256(abi.encodePacked(listingId, msg.sender));
        PurchaseCommit storage commit = purchaseCommits[commitKey];
        
        if (commit.buyer == address(0) || commit.revealed) {
            revert CommitNotFound();
        }

        // Verify commit hash
        bytes32 expectedHash = keccak256(abi.encodePacked(listingId, msg.sender, commit.maxPrice, nonce));
        if (commit.commitHash != expectedHash) {
            revert InvalidCommitHash();
        }

        // Check timing constraints - using block.number for better security
        if (block.number < commit.commitTime + COMMIT_REVEAL_DELAY_BLOCKS) {
            revert CommitNotReady();
        }
        
        if (block.number < commit.blockNumber + MIN_BLOCK_DELAY) {
            revert BlockDelayNotMet();
        }

        // Check if commit has expired (24 hours) - using block.number
        if (block.number > commit.commitTime + COMMIT_EXPIRE_BLOCKS) {
            revert CommitExpired();
        }
    }

    /**
     * @dev Calculate fees and update state for reveal purchase
     * @param listingId The listing ID
     * @param price The listing price
     * @return feeAmount The calculated fee amount
     * @return sellerAmount The amount to send to seller
     */
    function _calculateFeesAndUpdateState(uint256 listingId, uint256 price) internal returns (uint256 feeAmount, uint256 sellerAmount) {
        // Calculate fees
        feeAmount = (price * marketplaceFee) / BASIS_POINTS;
        sellerAmount = price - feeAmount;

        // Update all state variables first (checks-effects-interactions pattern)
        totalVolume += price;
        totalFees += feeAmount;
        
        Listing storage listing = listings[listingId];
        listing.isActive = false;
        isActiveListing[listingId] = false;
        
        bytes32 commitKey = keccak256(abi.encodePacked(listingId, msg.sender));
        PurchaseCommit storage commit = purchaseCommits[commitKey];
        commit.revealed = true;
    }

    /**
     * @dev Update gas monitoring statistics
     * @param gasStart The gas left at function start
     */
    function _updateGasMonitoring(uint256 gasStart) internal {
        uint256 gasUsed = gasStart - gasleft();
        userGasUsage[msg.sender] += gasUsed;
        totalGasUsed += gasUsed;
        if (totalListings > 0) {
            averageGasPerTransaction = totalGasUsed / totalListings;
        }
    }

    /**
     * @dev Execute all transfers for reveal purchase
     * @param listing The listing struct
     * @param feeAmount The fee amount
     * @param sellerAmount The seller amount
     */
    function _executeRevealTransfers(Listing storage listing, uint256 feeAmount, uint256 sellerAmount) internal {
        // Transfer NFT to buyer
        SafeTransfer.safeTransferNFT(
            listing.nftContract,
            listing.seller,
            msg.sender,
            listing.tokenId
        );

        // Transfer payment to seller
        SafeTransfer.safeTransferETH(payable(listing.seller), sellerAmount);

        // Transfer fees to payment splitter
        if (feeAmount > 0) {
            SafeTransfer.safeTransferETH(payable(paymentSplitter), feeAmount);
        }

        // Refund excess payment
        if (msg.value > listing.price) {
            SafeTransfer.safeTransferETH(payable(msg.sender), msg.value - listing.price);
        }
    }

    /**
     * @dev Emit all events for reveal purchase
     * @param listingId The listing ID
     * @param listing The listing struct
     * @param nonce The nonce used
     */
    function _emitRevealEvents(uint256 listingId, Listing storage listing, uint256 nonce) internal {
        emit ItemSold(
            msg.sender,
            listing.seller,
            listing.nftContract,
            listing.tokenId,
            listing.price,
            listingId
        );
        
        emit PurchaseRevealed(
            msg.sender,
            listingId,
            listing.price,
            nonce,
            block.timestamp
        );
        
        uint256 gasUsed = gasleft();
        emit GasUsageRecorded(msg.sender, gasUsed, block.timestamp);
    }
}
