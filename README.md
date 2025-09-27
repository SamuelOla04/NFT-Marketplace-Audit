# Artify Marketplace

A decentralized NFT marketplace built on Ethereum with integrated royalty distribution system.

## Overview

Artify Marketplace is a comprehensive NFT trading platform that allows users to:
- List NFTs for sale
- Buy NFTs with ETH
- Manage royalty distributions
- Handle marketplace fees automatically

## Features

### Core Marketplace Features
- **NFT Listing**: List any ERC721 NFT for sale
- **Buy/Sell**: Purchase NFTs with ETH payments
- **Price Management**: Update listing prices
- **Fee Collection**: Automatic marketplace fee collection
- **Pausable**: Emergency pause functionality

### Payment Distribution
- **Multi-payee Support**: Distribute payments to multiple recipients
- **Proportional Shares**: Customizable share percentages
- **Automatic Distribution**: Batch payment releases
- **Individual Releases**: Per-payee payment releases

### Security Features
- **Reentrancy Protection**: Prevents reentrancy attacks
- **Access Control**: Owner-only administrative functions
- **Safe Transfers**: Secure NFT and ETH transfers
- **Input Validation**: Comprehensive input validation

## Contract Architecture

```
Artify-Market/
├── contracts/
│   ├── Marketplace.sol         # Core marketplace contract
│   ├── PaymentSplitter.sol     # Royalty distribution contract
│   ├── interfaces/
│   │   ├── IMarketplace.sol    # Marketplace interface
│   │   └── IPaymentSplitter.sol# PaymentSplitter interface
│   └── utils/
│       └── SafeTransfer.sol    # Transfer utilities
├── test/
│   ├── Marketplace.test.js     # Marketplace tests
│   └── PaymentSplitter.test.js # PaymentSplitter tests
├── scripts/
│   └── deploy.js               # Deployment script
└── audit/
    └── AUDIT_REPORT.md         # Security audit report
```

## Smart Contracts

### Marketplace.sol
The core marketplace contract that handles:
- NFT listing and delisting
- Buy/sell transactions
- Fee collection and distribution
- Price updates
- Emergency controls

**Key Functions:**
- `listItem()` - List an NFT for sale
- `buyItem()` - Purchase a listed NFT
- `delistItem()` - Remove an NFT from sale
- `updatePrice()` - Update listing price

### PaymentSplitter.sol
Handles royalty and fee distribution to multiple payees:
- Dynamic payee management
- Proportional payment distribution
- Individual and batch releases
- Share management

**Key Functions:**
- `addPayee()` - Add a new payee
- `removePayee()` - Remove a payee
- `release()` - Release payment to a payee
- `releaseAll()` - Release all pending payments

### SafeTransfer.sol
Utility library for secure transfers:
- Safe NFT transfers
- Safe ETH transfers
- Safe ERC20 transfers
- Interface validation

## Installation

1. Clone the repository:
```bash
git clone https://github.com/artify/artify-marketplace.git
cd artify-marketplace
```

2. Install dependencies:
```bash
npm install
```

3. Set up environment variables:
```bash
cp env.example .env
# Edit .env with your configuration
```

## Configuration

### Environment Variables
- `PRIVATE_KEY` - Your wallet private key
- `SEPOLIA_RPC_URL` - Sepolia testnet RPC URL
- `MAINNET_RPC_URL` - Mainnet RPC URL
- `ETHERSCAN_API_KEY` - Etherscan API key for verification

### Network Configuration
The project supports multiple networks:
- Hardhat (local development)
- Sepolia (testnet)
- Mainnet
- Polygon
- BSC

## Usage

### Compilation
```bash
npm run compile
```

### Testing
```bash
# Run all tests
npm run test

# Run tests with gas reporting
npm run test:gas

# Run tests with coverage
npm run test:coverage
```

### Deployment

#### Local Development
```bash
# Start local node
npm run node

# Deploy to local network
npm run deploy:local
```

#### Testnet Deployment
```bash
# Deploy to Sepolia
npm run deploy:sepolia

# Verify contracts
npm run verify:sepolia
```

#### Mainnet Deployment
```bash
# Deploy to mainnet
npm run deploy:mainnet

# Verify contracts
npm run verify:mainnet
```

## Testing

The project includes comprehensive tests covering:
- Contract deployment
- Core functionality
- Edge cases
- Error conditions
- Gas optimization
- Security scenarios

### Test Structure
- **Unit Tests**: Individual function testing
- **Integration Tests**: Contract interaction testing
- **Security Tests**: Vulnerability testing
- **Gas Tests**: Gas usage optimization

## Security

### Audit Status
- [ ] Security audit completed
- [ ] All critical issues resolved
- [ ] All high-priority issues resolved
- [ ] Code review completed

### Security Features
- Reentrancy protection
- Access control
- Input validation
- Safe transfer patterns
- Emergency pause functionality

### Known Issues
See the [AUDIT_REPORT.md](audit/AUDIT_REPORT.md) for detailed security analysis.

## Gas Optimization

The contracts are optimized for gas efficiency:
- Efficient storage patterns
- Batch operations where possible
- Minimal external calls
- Optimized data structures

### Gas Usage Estimates
- `listItem()`: ~150,000 gas
- `buyItem()`: ~200,000 gas
- `delistItem()`: ~50,000 gas
- `updatePrice()`: ~30,000 gas

## API Reference

### Marketplace Contract

#### Events
```solidity
event ItemListed(address indexed seller, address indexed nftContract, uint256 indexed tokenId, uint256 price, uint256 listingId);
event ItemSold(address indexed buyer, address indexed seller, address indexed nftContract, uint256 tokenId, uint256 price, uint256 listingId);
event ItemDelisted(address indexed seller, address indexed nftContract, uint256 indexed tokenId, uint256 listingId);
event PriceUpdated(address indexed seller, address indexed nftContract, uint256 indexed tokenId, uint256 oldPrice, uint256 newPrice, uint256 listingId);
```

#### Functions
```solidity
function listItem(address nftContract, uint256 tokenId, uint256 price) external;
function buyItem(uint256 listingId) external payable;
function delistItem(uint256 listingId) external;
function updatePrice(uint256 listingId, uint256 newPrice) external;
```

### PaymentSplitter Contract

#### Events
```solidity
event PaymentReceived(address indexed from, uint256 amount);
event PaymentReleased(address indexed to, uint256 amount);
event PayeeAdded(address indexed account, uint256 shares);
event PayeeRemoved(address indexed account);
```

#### Functions
```solidity
function addPayee(address account, uint256 shares) external;
function removePayee(address account) external;
function release(address payable account) external;
function releaseAll() external;
```

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Add tests for new functionality
5. Run the test suite
6. Submit a pull request

### Development Guidelines
- Follow Solidity best practices
- Write comprehensive tests
- Document all functions
- Use consistent coding style
- Optimize for gas efficiency

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Support

For support and questions:
- Create an issue on GitHub
- Join our Discord community
- Contact the development team

## Roadmap

### Phase 1 (Current)
- [x] Core marketplace functionality
- [x] Payment distribution system
- [x] Basic security features
- [x] Test coverage

### Phase 2 (Planned)
- [ ] ERC20 token support
- [ ] Auction functionality
- [ ] Advanced royalty features
- [ ] Multi-signature support

### Phase 3 (Future)
- [ ] Cross-chain support
- [ ] Advanced analytics
- [ ] Mobile SDK
- [ ] API integration

## Disclaimer

This software is provided "as is" without warranty. Use at your own risk. The developers are not responsible for any losses or damages resulting from the use of this software.

## Changelog

### Version 1.0.0
- Initial release
- Core marketplace functionality
- Payment distribution system
- Comprehensive test suite
- Security audit completed
