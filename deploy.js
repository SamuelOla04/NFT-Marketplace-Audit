const { ethers } = require("hardhat");

async function main() {
  console.log("Starting deployment of Artify Marketplace...");

  // Get the deployer account
  const [deployer] = await ethers.getSigners();
  console.log("Deploying contracts with the account:", deployer.address);
  console.log("Account balance:", (await deployer.getBalance()).toString());

  // Deployment parameters
  const MARKETPLACE_FEE = 250; // 2.5% in basis points
  const INITIAL_PAYEES = [
    {
      address: deployer.address, // Replace with actual addresses
      shares: 5000 // 50% of fees
    },
    {
      address: "0x742d35Cc6634C0532925a3b8D4C9db96C4b4d8b6", // Replace with actual address
      shares: 3000 // 30% of fees
    },
    {
      address: "0x8ba1f109551bD432803012645Hac136c0c8B1288", // Replace with actual address
      shares: 2000 // 20% of fees
    }
  ];

  try {
    // Step 1: Deploy PaymentSplitter
    console.log("\n1. Deploying PaymentSplitter...");
    const PaymentSplitter = await ethers.getContractFactory("PaymentSplitter");
    const paymentSplitter = await PaymentSplitter.deploy();
    await paymentSplitter.deployed();
    console.log("PaymentSplitter deployed to:", paymentSplitter.address);

    // Step 2: Add initial payees to PaymentSplitter
    console.log("\n2. Adding initial payees to PaymentSplitter...");
    for (const payee of INITIAL_PAYEES) {
      try {
        const tx = await paymentSplitter.addPayee(payee.address, payee.shares);
        await tx.wait();
        console.log(`Added payee ${payee.address} with ${payee.shares} shares`);
      } catch (error) {
        console.error(`Failed to add payee ${payee.address}:`, error.message);
      }
    }

    // Step 3: Deploy Marketplace
    console.log("\n3. Deploying Marketplace...");
    const Marketplace = await ethers.getContractFactory("Marketplace");
    const marketplace = await Marketplace.deploy(MARKETPLACE_FEE, paymentSplitter.address);
    await marketplace.deployed();
    console.log("Marketplace deployed to:", marketplace.address);

    // Step 4: Verify deployment
    console.log("\n4. Verifying deployment...");
    
    // Check PaymentSplitter
    const totalShares = await paymentSplitter.totalShares();
    const payeeCount = await paymentSplitter.payeeCount();
    console.log(`PaymentSplitter - Total shares: ${totalShares}, Payee count: ${payeeCount}`);

    // Check Marketplace
    const marketplaceFee = await marketplace.marketplaceFee();
    const paymentSplitterAddress = await marketplace.paymentSplitter();
    console.log(`Marketplace - Fee: ${marketplaceFee} basis points, PaymentSplitter: ${paymentSplitterAddress}`);

    // Step 5: Save deployment info
    const deploymentInfo = {
      network: await ethers.provider.getNetwork(),
      deployer: deployer.address,
      contracts: {
        PaymentSplitter: {
          address: paymentSplitter.address,
          totalShares: totalShares.toString(),
          payeeCount: payeeCount.toString()
        },
        Marketplace: {
          address: marketplace.address,
          fee: marketplaceFee.toString(),
          paymentSplitter: paymentSplitterAddress
        }
      },
      payees: INITIAL_PAYEES.map(payee => ({
        address: payee.address,
        shares: payee.shares.toString()
      })),
      timestamp: new Date().toISOString()
    };

    // Write deployment info to file
    const fs = require('fs');
    const path = require('path');
    const deploymentPath = path.join(__dirname, '..', 'deployments', `${await ethers.provider.getNetwork().then(n => n.name)}.json`);
    
    // Create deployments directory if it doesn't exist
    const deploymentsDir = path.dirname(deploymentPath);
    if (!fs.existsSync(deploymentsDir)) {
      fs.mkdirSync(deploymentsDir, { recursive: true });
    }
    
    fs.writeFileSync(deploymentPath, JSON.stringify(deploymentInfo, null, 2));
    console.log(`\nDeployment info saved to: ${deploymentPath}`);

    // Step 6: Display summary
    console.log("\n" + "=".repeat(60));
    console.log("DEPLOYMENT SUMMARY");
    console.log("=".repeat(60));
    console.log(`Network: ${deploymentInfo.network.name} (Chain ID: ${deploymentInfo.network.chainId})`);
    console.log(`Deployer: ${deployer.address}`);
    console.log(`PaymentSplitter: ${paymentSplitter.address}`);
    console.log(`Marketplace: ${marketplace.address}`);
    console.log(`Marketplace Fee: ${marketplaceFee} basis points (${(marketplaceFee / 100).toFixed(2)}%)`);
    console.log(`Total Payees: ${payeeCount}`);
    console.log(`Total Shares: ${totalShares}`);
    console.log("=".repeat(60));

    // Step 7: Instructions for next steps
    console.log("\nNEXT STEPS:");
    console.log("1. Verify contracts on block explorer (if on mainnet/testnet)");
    console.log("2. Update frontend with contract addresses");
    console.log("3. Test the contracts with sample transactions");
    console.log("4. Consider setting up monitoring and alerts");
    console.log("5. Update documentation with deployment details");

    // Step 8: Gas usage summary
    const receipt = await marketplace.deployTransaction.wait();
    console.log(`\nGas used for Marketplace deployment: ${receipt.gasUsed.toString()}`);

  } catch (error) {
    console.error("Deployment failed:", error);
    process.exit(1);
  }
}

// Helper function to verify contract deployment
async function verifyContract(contractAddress, constructorArgs, contractName) {
  try {
    console.log(`\nVerifying ${contractName}...`);
    await hre.run("verify:verify", {
      address: contractAddress,
      constructorArguments: constructorArgs,
    });
    console.log(`${contractName} verified successfully!`);
  } catch (error) {
    console.error(`Failed to verify ${contractName}:`, error.message);
  }
}

// Helper function to check contract state
async function checkContractState(contract, contractName) {
  try {
    console.log(`\nChecking ${contractName} state...`);
    
    if (contractName === "PaymentSplitter") {
      const totalShares = await contract.totalShares();
      const payeeCount = await contract.payeeCount();
      const balance = await ethers.provider.getBalance(contract.address);
      console.log(`  Total Shares: ${totalShares}`);
      console.log(`  Payee Count: ${payeeCount}`);
      console.log(`  Contract Balance: ${ethers.utils.formatEther(balance)} ETH`);
    } else if (contractName === "Marketplace") {
      const fee = await contract.marketplaceFee();
      const totalListings = await contract.getTotalListings();
      const stats = await contract.getMarketplaceStats();
      console.log(`  Marketplace Fee: ${fee} basis points`);
      console.log(`  Total Listings: ${totalListings}`);
      console.log(`  Total Volume: ${ethers.utils.formatEther(stats.totalVolume)} ETH`);
      console.log(`  Total Fees: ${ethers.utils.formatEther(stats.totalFees)} ETH`);
    }
  } catch (error) {
    console.error(`Failed to check ${contractName} state:`, error.message);
  }
}

// Export functions for use in other scripts
module.exports = {
  main,
  verifyContract,
  checkContractState
};

// Run deployment if this script is executed directly
if (require.main === module) {
  main()
    .then(() => process.exit(0))
    .catch((error) => {
      console.error(error);
      process.exit(1);
    });
}
