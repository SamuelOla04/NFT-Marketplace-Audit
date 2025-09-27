const { expect } = require("chai");
const { ethers } = require("hardhat");
const { loadFixture } = require("@nomicfoundation/hardhat-network-helpers");

describe("PaymentSplitter", function () {
  // Deploy fixture for testing
  async function deployPaymentSplitterFixture() {
    const [owner, payee1, payee2, payee3, externalUser] = await ethers.getSigners();

    const PaymentSplitter = await ethers.getContractFactory("PaymentSplitter");
    const paymentSplitter = await PaymentSplitter.deploy();
    await paymentSplitter.waitForDeployment();

    return {
      paymentSplitter,
      owner,
      payee1,
      payee2,
      payee3,
      externalUser,
    };
  }

  describe("Deployment", function () {
    it("Should deploy with correct initial state", async function () {
      const { paymentSplitter } = await loadFixture(deployPaymentSplitterFixture);
      
      expect(await paymentSplitter.totalShares()).to.equal(0);
      expect(await paymentSplitter.totalReleased()).to.equal(0);
      expect(await paymentSplitter.payeeCount()).to.equal(0);
    });
  });

  describe("Adding Payees", function () {
    it("Should allow owner to add payees", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await expect(paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000))
        .to.emit(paymentSplitter, "PayeeAdded")
        .withArgs(await payee1.getAddress(), 1000);
      
      expect(await paymentSplitter.totalShares()).to.equal(1000);
      expect(await paymentSplitter.payeeCount()).to.equal(1);
      expect(await paymentSplitter.isPayee(await payee1.getAddress())).to.be.true;
    });

    it("Should revert if adding payee with zero shares", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await expect(
        paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 0)
      ).to.be.revertedWithCustomError(paymentSplitter, "ZeroShares");
    });

    it("Should revert if adding zero address", async function () {
      const { paymentSplitter, owner } = await loadFixture(deployPaymentSplitterFixture);
      
      await expect(
        paymentSplitter.connect(owner).addPayee(ethers.ZeroAddress, 1000)
      ).to.be.revertedWithCustomError(paymentSplitter, "InvalidAddress");
    });

    it("Should revert if payee already exists", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      await expect(
        paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 500)
      ).to.be.revertedWithCustomError(paymentSplitter, "PayeeAlreadyExists");
    });

    it("Should revert if non-owner tries to add payee", async function () {
      const { paymentSplitter, payee1, payee2 } = await loadFixture(deployPaymentSplitterFixture);
      
      await expect(
        paymentSplitter.connect(payee1).addPayee(await payee2.getAddress(), 1000)
      ).to.be.revertedWith("Ownable: caller is not the owner");
    });
  });

  describe("Removing Payees", function () {
    it("Should allow owner to remove payees", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payee first
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      expect(await paymentSplitter.payeeCount()).to.equal(1);
      
      // Remove payee
      await expect(paymentSplitter.connect(owner).removePayee(await payee1.getAddress()))
        .to.emit(paymentSplitter, "PayeeRemoved")
        .withArgs(await payee1.getAddress());
      
      expect(await paymentSplitter.payeeCount()).to.equal(0);
      expect(await paymentSplitter.totalShares()).to.equal(0);
      expect(await paymentSplitter.isPayee(await payee1.getAddress())).to.be.false;
    });

    it("Should release pending payments before removal", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payee
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      // Send ETH to contract
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("1.0")
      });
      
      const payeeBalanceBefore = await ethers.provider.getBalance(await payee1.getAddress());
      
      // Remove payee (should release pending payment)
      await paymentSplitter.connect(owner).removePayee(await payee1.getAddress());
      
      const payeeBalanceAfter = await ethers.provider.getBalance(await payee1.getAddress());
      expect(payeeBalanceAfter - payeeBalanceBefore).to.equal(ethers.parseEther("1.0"));
    });

    it("Should revert if removing non-existent payee", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await expect(
        paymentSplitter.connect(owner).removePayee(await payee1.getAddress())
      ).to.be.revertedWithCustomError(paymentSplitter, "PayeeNotFound");
    });
  });

  describe("Updating Shares", function () {
    it("Should allow owner to update payee shares", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payee
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      // Update shares
      await expect(paymentSplitter.connect(owner).updateShares(await payee1.getAddress(), 1500))
        .to.emit(paymentSplitter, "SharesUpdated")
        .withArgs(await payee1.getAddress(), 1000, 1500);
      
      expect(await paymentSplitter.totalShares()).to.equal(1500);
      
      const payeeInfo = await paymentSplitter.getPayeeInfo(await payee1.getAddress());
      expect(payeeInfo.shares).to.equal(1500);
    });

    it("Should release pending payments before updating shares", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payee
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      // Send ETH to contract
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("1.0")
      });
      
      const payeeBalanceBefore = await ethers.provider.getBalance(await payee1.getAddress());
      
      // Update shares (should release pending payment)
      await paymentSplitter.connect(owner).updateShares(await payee1.getAddress(), 1500);
      
      const payeeBalanceAfter = await ethers.provider.getBalance(await payee1.getAddress());
      expect(payeeBalanceAfter - payeeBalanceBefore).to.equal(ethers.parseEther("1.0"));
    });

    it("Should revert if updating shares to zero", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      await expect(
        paymentSplitter.connect(owner).updateShares(await payee1.getAddress(), 0)
      ).to.be.revertedWithCustomError(paymentSplitter, "ZeroShares");
    });
  });

  describe("Payment Distribution", function () {
    it("Should distribute payments proportionally", async function () {
      const { paymentSplitter, owner, payee1, payee2 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payees with different shares
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 3000); // 30%
      await paymentSplitter.connect(owner).addPayee(await payee2.getAddress(), 7000); // 70%
      
      // Send ETH to contract
      const totalAmount = ethers.parseEther("10.0");
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: totalAmount
      });
      
      const payee1BalanceBefore = await ethers.provider.getBalance(await payee1.getAddress());
      const payee2BalanceBefore = await ethers.provider.getBalance(await payee2.getAddress());
      
      // Release payments
      await paymentSplitter.connect(owner).releaseAll();
      
      const payee1BalanceAfter = await ethers.provider.getBalance(await payee1.getAddress());
      const payee2BalanceAfter = await ethers.provider.getBalance(await payee2.getAddress());
      
      // Payee1 should receive 30% (3 ETH)
      expect(payee1BalanceAfter - payee1BalanceBefore).to.equal(ethers.parseEther("3.0"));
      
      // Payee2 should receive 70% (7 ETH)
      expect(payee2BalanceAfter - payee2BalanceBefore).to.equal(ethers.parseEther("7.0"));
    });

    it("Should allow individual payee to release their payment", async function () {
      const { paymentSplitter, owner, payee1, payee2 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payees
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 5000);
      await paymentSplitter.connect(owner).addPayee(await payee2.getAddress(), 5000);
      
      // Send ETH to contract
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("2.0")
      });
      
      const payee1BalanceBefore = await ethers.provider.getBalance(await payee1.getAddress());
      
      // Payee1 releases their payment
      await paymentSplitter.connect(payee1).release(await payee1.getAddress());
      
      const payee1BalanceAfter = await ethers.provider.getBalance(await payee1.getAddress());
      expect(payee1BalanceAfter - payee1BalanceBefore).to.be.closeTo(ethers.parseEther("1.0"), ethers.parseEther("0.01"));
      
      // Payee2 should still have pending payment
      expect(await paymentSplitter.getPendingPayment(await payee2.getAddress())).to.equal(ethers.parseEther("1.0"));
    });

    it("Should handle multiple payments correctly", async function () {
      const { paymentSplitter, owner, payee1, payee2 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payees
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 4000); // 40%
      await paymentSplitter.connect(owner).addPayee(await payee2.getAddress(), 6000); // 60%
      
      // Send first payment
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("5.0")
      });
      
      // Release first payment
      await paymentSplitter.connect(owner).releaseAll();
      
      // Send second payment
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("10.0")
      });
      
      // Check pending payments
      expect(await paymentSplitter.getPendingPayment(await payee1.getAddress())).to.equal(ethers.parseEther("4.0")); // 40% of 10
      expect(await paymentSplitter.getPendingPayment(await payee2.getAddress())).to.equal(ethers.parseEther("6.0")); // 60% of 10
    });
  });

  describe("View Functions", function () {
    it("Should return correct payee information", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      const payeeInfo = await paymentSplitter.getPayeeInfo(await payee1.getAddress());
      expect(payeeInfo.account).to.equal(await payee1.getAddress());
      expect(payeeInfo.shares).to.equal(1000);
      expect(payeeInfo.totalReleased).to.equal(0);
    });

    it("Should return correct pending payment amounts", async function () {
      const { paymentSplitter, owner, payee1, payee2 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add payees
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 3000);
      await paymentSplitter.connect(owner).addPayee(await payee2.getAddress(), 7000);
      
      // Send ETH
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("10.0")
      });
      
      // Check pending payments
      expect(await paymentSplitter.getPendingPayment(await payee1.getAddress())).to.equal(ethers.parseEther("3.0"));
      expect(await paymentSplitter.getPendingPayment(await payee2.getAddress())).to.equal(ethers.parseEther("7.0"));
      expect(await paymentSplitter.getTotalPendingPayments()).to.equal(ethers.parseEther("10.0"));
    });

    it("Should return all payees", async function () {
      const { paymentSplitter, owner, payee1, payee2, payee3 } = await loadFixture(deployPaymentSplitterFixture);
      
      // Add multiple payees
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      await paymentSplitter.connect(owner).addPayee(await payee2.getAddress(), 2000);
      await paymentSplitter.connect(owner).addPayee(await payee3.getAddress(), 3000);
      
      const allPayees = await paymentSplitter.getAllPayees();
      expect(allPayees.length).to.equal(3);
      expect(allPayees).to.include(await payee1.getAddress());
      expect(allPayees).to.include(await payee2.getAddress());
      expect(allPayees).to.include(await payee3.getAddress());
    });

    it("Should return payee at specific index", async function () {
      const { paymentSplitter, owner, payee1, payee2 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      await paymentSplitter.connect(owner).addPayee(await payee2.getAddress(), 2000);
      
      expect(await paymentSplitter.getPayeeAtIndex(0)).to.equal(await payee1.getAddress());
      expect(await paymentSplitter.getPayeeAtIndex(1)).to.equal(await payee2.getAddress());
    });
  });

  describe("Receive Function", function () {
    it("Should accept ETH payments", async function () {
      const { paymentSplitter, owner } = await loadFixture(deployPaymentSplitterFixture);
      
      const amount = ethers.parseEther("1.0");
      
      await expect(
        owner.sendTransaction({
          to: await paymentSplitter.getAddress(),
          value: amount
        })
      ).to.emit(paymentSplitter, "PaymentReceived")
        .withArgs(await owner.getAddress(), amount);
      
      expect(await ethers.provider.getBalance(await paymentSplitter.getAddress())).to.equal(amount);
    });
  });

  describe("Pausable", function () {
    it("Should not allow operations when paused", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).pause();
      
      await expect(
        paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000)
      ).to.be.revertedWith("Pausable: paused");
    });

    it("Should allow operations when unpaused", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).pause();
      await paymentSplitter.connect(owner).unpause();
      
      await expect(paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000))
        .to.emit(paymentSplitter, "PayeeAdded");
    });
  });

  describe("Emergency Functions", function () {
    it("Should allow owner to emergency withdraw", async function () {
      const { paymentSplitter, owner } = await loadFixture(deployPaymentSplitterFixture);
      
      // Send ETH to contract
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("1.0")
      });
      
      const ownerBalanceBefore = await ethers.provider.getBalance(await owner.getAddress());
      
      await paymentSplitter.connect(owner).requestEmergencyWithdraw();
      // Fast forward time to meet the delay requirement
      await ethers.provider.send("evm_increaseTime", [7 * 24 * 60 * 60]); // 7 days
      await ethers.provider.send("evm_mine");
      await paymentSplitter.connect(owner).executeEmergencyWithdraw();
      
      const ownerBalanceAfter = await ethers.provider.getBalance(await owner.getAddress());
      expect(ownerBalanceAfter - ownerBalanceBefore).to.be.closeTo(
        ethers.parseEther("1.0"),
        ethers.parseEther("0.01")
      );
    });
  });

  describe("Edge Cases", function () {
    it("Should handle zero balance correctly", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      expect(await paymentSplitter.getPendingPayment(await payee1.getAddress())).to.equal(0);
      expect(await paymentSplitter.getTotalPendingPayments()).to.equal(0);
    });

    it("Should handle single payee correctly", async function () {
      const { paymentSplitter, owner, payee1 } = await loadFixture(deployPaymentSplitterFixture);
      
      await paymentSplitter.connect(owner).addPayee(await payee1.getAddress(), 1000);
      
      // Send ETH
      await owner.sendTransaction({
        to: await paymentSplitter.getAddress(),
        value: ethers.parseEther("5.0")
      });
      
      const payee1BalanceBefore = await ethers.provider.getBalance(await payee1.getAddress());
      
      await paymentSplitter.connect(owner).releaseAll();
      
      const payee1BalanceAfter = await ethers.provider.getBalance(await payee1.getAddress());
      expect(payee1BalanceAfter - payee1BalanceBefore).to.equal(ethers.parseEther("5.0"));
    });
  });
});
