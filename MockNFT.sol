// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Counters.sol";

/**
 * @title MockNFT
 * @dev Mock NFT contract for testing purposes
 * @notice This contract is used for testing the marketplace functionality
 */
contract MockNFT is ERC721, Ownable {
    using Counters for Counters.Counter;
    
    Counters.Counter private _tokenIdCounter;
    
    // Base URI for token metadata
    string private _baseTokenURI;
    
    // Events
    event TokenMinted(address indexed to, uint256 indexed tokenId);
    event BaseURIUpdated(string newBaseURI);
    
    constructor(string memory tokenName, string memory tokenSymbol) ERC721(tokenName, tokenSymbol) {}
    
    /**
     * @dev Mint a new token to the specified address
     * @param to The address to mint the token to
     * @return The token ID of the minted token
     */
    function mint(address to) external onlyOwner returns (uint256) {
        uint256 tokenId = _tokenIdCounter.current();
        _tokenIdCounter.increment();
        _mint(to, tokenId);
        emit TokenMinted(to, tokenId);
        return tokenId;
    }
    
    /**
     * @dev Mint a specific token ID to the specified address
     * @param to The address to mint the token to
     * @param tokenId The specific token ID to mint
     */
    function mint(address to, uint256 tokenId) external onlyOwner {
        _mint(to, tokenId);
        emit TokenMinted(to, tokenId);
    }
    
    /**
     * @dev Batch mint multiple tokens to the specified address
     * @param to The address to mint the tokens to
     * @param amount The number of tokens to mint
     */
    function batchMint(address to, uint256 amount) external onlyOwner {
        for (uint256 i = 0; i < amount; i++) {
            uint256 tokenId = _tokenIdCounter.current();
            _tokenIdCounter.increment();
            _mint(to, tokenId);
            emit TokenMinted(to, tokenId);
        }
    }
    
    /**
     * @dev Set the base URI for token metadata
     * @param baseURI The new base URI
     */
    function setBaseURI(string memory baseURI) external onlyOwner {
        _baseTokenURI = baseURI;
        emit BaseURIUpdated(baseURI);
    }
    
    /**
     * @dev Get the base URI for token metadata
     * @return The base URI
     */
    function _baseURI() internal view override returns (string memory) {
        return _baseTokenURI;
    }
    
    /**
     * @dev Get the current token counter value
     * @return The current token counter value
     */
    function getCurrentTokenId() external view returns (uint256) {
        return _tokenIdCounter.current();
    }
    
    /**
     * @dev Get the total number of tokens minted
     * @return The total number of tokens minted
     */
    function totalSupply() external view returns (uint256) {
        return _tokenIdCounter.current();
    }
    
    /**
     * @dev Check if a token exists
     * @param tokenId The token ID to check
     * @return True if the token exists
     */
    function exists(uint256 tokenId) external view returns (bool) {
        return _exists(tokenId);
    }
}
