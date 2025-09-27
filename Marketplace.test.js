const { expect } = require("chai");
const { ethers } = require("hardhat");
const { loadFixture } = require("@nomicfoundation/hardhat-network-helpers");

describe("Marketplace", function () {
  // Deploy fixture for testing
  async function deployMarketplaceFixture() {
    const [owner, seller, buyer, feeRecipient] = await ethers.getSigners();

    // Deploy PaymentSplitter first
    const PaymentSplitter = await ethers.getContractFactory("PaymentSplitter");
    const paymentSplitter = await PaymentSplitter.deploy();
    await paymentSplitter.waitForDeployment();
    const paymentSplitterAddress = await paymentSplitter.getAddress();

    // Deploy Marketplacewhat
    const Marketplace = await ethers.getContractFactory("Marketplace");
    const marketplace = await Marketplace.deploy(250, paymentSplitterAddress); // 2.5% fee
    await marketplace.waitForDeployment();

    // Deploy a mock NFT contract for testing
    const MockNFT = await ethers.getContractFactory("MockNFT");
    const mockNFT = await MockNFT.deploy("Test NFT", "TNFT");
    await mockNFT.waitForDeployment();

    return {
      marketplace,
      paymentSplitter,
      mockNFT,
      owner,
      seller,
      buyer,
      feeRecipient,
    };
  }

  describe("Deployment", function () {
    it("Should set the correct marketplace fee", async function () {
      const { marketplace } = await loadFixture(deployMarketplaceFixture);
      expect(await marketplace.marketplaceFee()).to.equal(250); // 2.5%
    });

    it("Should set the correct payment splitter", async function () {
      const { marketplace, paymentSplitter } = await loadFixture(deployMarketplaceFixture);
      expect(await marketplace.paymentSplitter()).to.equal(await paymentSplitter.getAddress());
    });

    it("Should revert if fee is too high", async function () {
      const { paymentSplitter } = await loadFixture(deployMarketplaceFixture);
      const Marketplace = await ethers.getContractFactory("Marketplace");
      await expect(
        Marketplace.deploy(1001, await paymentSplitter.getAddress()) // > 10%
      ).to.be.revertedWithCustomError(Marketplace, "FeeTooHigh");
    });

    it("Should revert if payment splitter is zero address", async function () {
      const Marketplace = await ethers.getContractFactory("Marketplace");
      await expect(
        Marketplace.deploy(250, ethers.ZeroAddress)
      ).to.be.revertedWithCustomError(Marketplace, "InvalidAddress");
    });
  });

  describe("Listing Items", function () {
    it("Should allow listing an NFT", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      // Mint NFT to seller
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      
      // Approve marketplace to transfer NFT
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      
      // List the NFT
      const price = ethers.parseEther("1.0");
      await expect(marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price))
        .to.emit(marketplace, "ItemListed")
        .withArgs(seller.address, await mockNFT.getAddress(), 1, price, 1);
      
      // Check listing details
      const listing = await marketplace.getListing(1);
      expect(listing.seller).to.equal(seller.address);
      expect(listing.nftContract).to.equal(await mockNFT.getAddress());
      expect(listing.tokenId).to.equal(1);
      expect(listing.price).to.equal(price);
      expect(listing.isActive).to.be.true;
    });

    it("Should revert if price is zero", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      
      await expect(
        marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, 0)
      ).to.be.revertedWithCustomError(marketplace, "InvalidPrice");
    });

    it("Should revert if not NFT owner", async function () {
      const { marketplace, mockNFT, seller, buyer } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      
      await expect(
        marketplace.connect(buyer).listItem(await mockNFT.getAddress(), 1, ethers.parseEther("1.0"))
      ).to.be.revertedWithCustomError(marketplace, "NotNFTOwner");
    });

    it("Should revert if not approved", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      // Don't approve marketplace
      
      await expect(
        marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, ethers.parseEther("1.0"))
      ).to.be.revertedWithCustomError(marketplace, "NotApproved");
    });

    it("Should revert if already listed", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      // Try to list again
      await expect(
        marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price)
      ).to.be.revertedWithCustomError(marketplace, "AlreadyListed");
    });
  });

  describe("Buying Items", function () {
    it("Should allow buying an NFT", async function () {
      const { marketplace, paymentSplitter, mockNFT, seller, buyer } = await loadFixture(deployMarketplaceFixture);
      
      // Setup: Mint, approve, and list NFT
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      // Buy the NFT
      const buyerBalanceBefore = await ethers.provider.getBalance(buyer.address);
      const sellerBalanceBefore = await ethers.provider.getBalance(seller.address);
      const paymentSplitterBalanceBefore = await ethers.provider.getBalance(await paymentSplitter.getAddress());
      
      await expect(
        marketplace.connect(buyer).buyItem(1, { value: price })
      ).to.emit(marketplace, "ItemSold")
        .withArgs(buyer.address, seller.address, await mockNFT.getAddress(), 1, price, 1);
      
      // Check NFT ownership
      expect(await mockNFT.ownerOf(1)).to.equal(buyer.address);
      
      // Check balances
      const buyerBalanceAfter = await ethers.provider.getBalance(buyer.address);
      const sellerBalanceAfter = await ethers.provider.getBalance(seller.address);
      const paymentSplitterBalanceAfter = await ethers.provider.getBalance(await paymentSplitter.getAddress());
      
      // Buyer should have paid the full price
      expect(buyerBalanceBefore - buyerBalanceAfter).to.be.closeTo(price, ethers.parseEther("0.01"));
      
      // Seller should receive price minus fee (2.5%)
      const expectedSellerAmount = (price * 9750n) / 10000n; // 97.5%
      expect(sellerBalanceAfter - sellerBalanceBefore).to.equal(expectedSellerAmount);
      
      // Payment splitter should receive the fee
      const expectedFeeAmount = (price * 250n) / 10000n; // 2.5%
      expect(paymentSplitterBalanceAfter - paymentSplitterBalanceBefore).to.equal(expectedFeeAmount);
      
      // Listing should be inactive
      const listing = await marketplace.getListing(1);
      expect(listing.isActive).to.be.false;
    });

    it("Should revert if insufficient payment", async function () {
      const { marketplace, mockNFT, seller, buyer } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      await expect(
        marketplace.connect(buyer).buyItem(1, { value: ethers.parseEther("0.5") })
      ).to.be.revertedWithCustomError(marketplace, "InsufficientPayment");
    });

    it("Should refund excess payment", async function () {
      const { marketplace, mockNFT, seller, buyer } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      const excessPayment = ethers.parseEther("1.5");
      const buyerBalanceBefore = await ethers.provider.getBalance(buyer.address);
      
      await marketplace.connect(buyer).buyItem(1, { value: excessPayment });
      
      const buyerBalanceAfter = await ethers.provider.getBalance(buyer.address);
      const totalCost = buyerBalanceBefore - buyerBalanceAfter;
      
      // Should only pay the listing price
      expect(totalCost).to.be.closeTo(price, ethers.parseEther("0.01"));
    });
  });

  describe("Delisting Items", function () {
    it("Should allow seller to delist their NFT", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      await expect(marketplace.connect(seller).delistItem(1))
        .to.emit(marketplace, "ItemDelisted")
        .withArgs(seller.address, await mockNFT.getAddress(), 1, 1);
      
      const listing = await marketplace.getListing(1);
      expect(listing.isActive).to.be.false;
    });

    it("Should revert if not the seller", async function () {
      const { marketplace, mockNFT, seller, buyer } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      await expect(
        marketplace.connect(buyer).delistItem(1)
      ).to.be.revertedWithCustomError(marketplace, "NotSeller");
    });
  });

  describe("Updating Prices", function () {
    it("Should allow seller to update price", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const oldPrice = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, oldPrice);
      
      // Fast forward time to meet the price update delay requirement (1 hour)
      await ethers.provider.send("evm_increaseTime", [60 * 60]); // 1 hour
      await ethers.provider.send("evm_mine");
      
      const newPrice = ethers.parseEther("1.05"); // 5% increase (within 10% limit)
      await expect(marketplace.connect(seller).updatePrice(1, newPrice))
        .to.emit(marketplace, "PriceUpdated")
        .withArgs(seller.address, await mockNFT.getAddress(), 1, oldPrice, newPrice, 1);
      
      const listing = await marketplace.getListing(1);
      expect(listing.price).to.equal(newPrice);
    });

    it("Should revert if new price is zero", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      await expect(
        marketplace.connect(seller).updatePrice(1, 0)
      ).to.be.revertedWithCustomError(marketplace, "InvalidPrice");
    });
  });

  describe("View Functions", function () {
    it("Should return correct listing information", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      const listing = await marketplace.getListing(1);
      expect(listing.seller).to.equal(seller.address);
      expect(listing.nftContract).to.equal(await mockNFT.getAddress());
      expect(listing.tokenId).to.equal(1);
      expect(listing.price).to.equal(price);
      expect(listing.isActive).to.be.true;
    });

    it("Should return active listings", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      // List multiple NFTs
      for (let i = 1; i <= 3; i++) {
        await mockNFT["mint(address,uint256)"](seller.address, i);
        await mockNFT.connect(seller).approve(await marketplace.getAddress(), i);
        await marketplace.connect(seller).listItem(await mockNFT.getAddress(), i, ethers.parseEther("1.0"));
      }
      
      const activeListings = await marketplace.getActiveListings();
      expect(activeListings.length).to.equal(3);
    });

    it("Should return listings by seller", async function () {
      const { marketplace, mockNFT, seller } = await loadFixture(deployMarketplaceFixture);
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, ethers.parseEther("1.0"));
      
      const sellerListings = await marketplace.getListingsBySeller(seller.address);
      expect(sellerListings.length).to.equal(1);
      expect(sellerListings[0].seller).to.equal(seller.address);
    });
  });

  describe("Admin Functions", function () {
    it("Should allow owner to update marketplace fee", async function () {
      const { marketplace, owner } = await loadFixture(deployMarketplaceFixture);
      
      await marketplace.connect(owner).setMarketplaceFee(500); // 5%
      expect(await marketplace.marketplaceFee()).to.equal(500);
    });

    it("Should revert if fee is too high", async function () {
      const { marketplace, owner } = await loadFixture(deployMarketplaceFixture);
      
      await expect(
        marketplace.connect(owner).setMarketplaceFee(1001) // > 10%
      ).to.be.revertedWithCustomError(marketplace, "FeeTooHigh");
    });

    it("Should allow owner to pause and unpause", async function () {
      const { marketplace, owner } = await loadFixture(deployMarketplaceFixture);
      
      await marketplace.connect(owner).pause();
      expect(await marketplace.paused()).to.be.true;
      
      await marketplace.connect(owner).unpause();
      expect(await marketplace.paused()).to.be.false;
    });
  });

  describe("Pausable", function () {
    it("Should not allow listing when paused", async function () {
      const { marketplace, mockNFT, seller, owner } = await loadFixture(deployMarketplaceFixture);
      
      await marketplace.connect(owner).pause();
      
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      
      await expect(
        marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, ethers.parseEther("1.0"))
      ).to.be.revertedWith("Pausable: paused");
    });

    it("Should not allow buying when paused", async function () {
      const { marketplace, mockNFT, seller, buyer, owner } = await loadFixture(deployMarketplaceFixture);
      
      // Setup listing
      await mockNFT["mint(address,uint256)"](seller.address, 1);
      await mockNFT.connect(seller).approve(await marketplace.getAddress(), 1);
      const price = ethers.parseEther("1.0");
      await marketplace.connect(seller).listItem(await mockNFT.getAddress(), 1, price);
      
      // Pause and try to buy
      await marketplace.connect(owner).pause();
      
      await expect(
        marketplace.connect(buyer).buyItem(1, { value: price })
      ).to.be.revertedWith("Pausable: paused");
    });
  });
});

// Mock NFT contract for testing
const MockNFT = `
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

contract MockNFT is ERC721, Ownable {
    uint256 private _tokenIdCounter;

    constructor() ERC721("MockNFT", "MNFT") {}

    function mint(address to, uint256 tokenId) external {
        _mint(to, tokenId);
    }

    function safeMint(address to) external {
        uint256 tokenId = _tokenIdCounter;
        _tokenIdCounter++;
        _safeMint(to, tokenId);
    }
}
`;
