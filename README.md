# ICG (Infinite ICP Glitch) - Custom ICRC Standard Implementation

## Overview
ICG is a custom ICRC token standard implementation that extends the base ICRC-1 and ICRC-2 standards with additional features for DEX integration and automated tax collection. The token implements a 5% tax rate on all DEX transactions, with tax proceeds automatically sent to a designated treasury account. This document outlines our development roadmap and integration strategy.

## Current Implementation Status
- ✅ Basic ICRC-1 compliance
- ✅ ICRC-2 approval system
- ✅ Custom DEX tax mechanism
- ✅ Treasury account management
- ✅ Transaction archiving system

## Development Roadmap

### Phase 1: Standard Enhancement (Current)
1. Complete DEX registry implementation
   - Add DEX whitelisting mechanism
   - Implement DEX verification system
   - Create DEX management interface

2. Tax System Refinement
   - Implement dynamic tax rates
   - Add tax distribution mechanism
   - Create tax reporting system

3. Security Enhancements
   - Add rate limiting
   - Implement transaction validation
   - Add security checks for DEX interactions

### Phase 2: KongSwap Integration
1. KongSwap Interface Development
   - Create KongSwap-specific adapter
   - Implement liquidity pool integration
   - Add swap validation system

2. DEX Integration Features
   - Automated liquidity provision
   - Swap fee handling
   - Price impact protection

3. Testing and Security
   - Comprehensive test suite
   - Security audit
   - Performance optimization

### Phase 3: Launch Preparation
1. Documentation
   - API documentation
   - Integration guides
   - Security best practices

2. Community Tools
   - Explorer integration
   - Analytics dashboard
   - Community governance tools

3. Launch Strategy
   - Phased rollout
   - Community engagement
   - Marketing materials

## Technical Architecture

### Core Components
1. Token Contract
   - ICRC-1/2 compliance
   - Custom tax mechanism
   - DEX integration layer

2. DEX Registry
   - Whitelist management
   - Verification system
   - Integration hooks

3. Treasury System
   - Tax collection
   - Distribution mechanism
   - Reporting system

### Integration Points
1. KongSwap
   - Liquidity pool integration
   - Swap interface
   - Fee handling

2. External Systems
   - Explorer integration
   - Analytics tools
   - Governance system

## Security Considerations
1. Smart Contract Security
   - Formal verification
   - Security audits
   - Bug bounty program

2. Integration Security
   - DEX verification
   - Transaction validation
   - Rate limiting

3. Operational Security
   - Access control
   - Emergency procedures
   - Monitoring systems

## Community and Governance
1. Community Engagement
   - Documentation
   - Support channels
   - Community feedback

2. Governance Structure
   - Proposal system
   - Voting mechanism
   - Parameter adjustment

## Next Steps
1. Complete current phase implementation
2. Begin KongSwap integration planning
3. Prepare for security audit
4. Develop community tools

## Contributing
We welcome contributions from the community. Please see our contributing guidelines for more information.

## License
[License information to be added]

## Contact
[Contact information to be added]

Welcome to your new `ICG-Infinite-ICP-Glitch-` project and to the Internet Computer development community. By default, creating a new project adds this README and some template files to your project directory. You can edit these template files to customize your project and to include your own code to speed up the development cycle.

To get started, you might want to explore the project directory structure and the default configuration file. Working with this project in your development environment will not affect any production deployment or identity tokens.

To learn more before you start working with `ICG-Infinite-ICP-Glitch-`, see the following documentation available online:

- [Quick Start](https://internetcomputer.org/docs/current/developer-docs/setup/deploy-locally)
- [SDK Developer Tools](https://internetcomputer.org/docs/current/developer-docs/setup/install)
- [Motoko Programming Language Guide](https://internetcomputer.org/docs/current/motoko/main/motoko)
- [Motoko Language Quick Reference](https://internetcomputer.org/docs/current/motoko/main/language-manual)

If you want to start working on your project right away, you might want to try the following commands:

```bash
cd ICG-Infinite-ICP-Glitch-/
dfx help
dfx canister --help
```

## Running the project locally

If you want to test your project locally, you can use the following commands:

```bash
# Starts the replica, running in the background
dfx start --background

# Deploys your canisters to the replica and generates your candid interface
dfx deploy
```

Once the job completes, your application will be available at `http://localhost:4943?canisterId={asset_canister_id}`.

If you have made changes to your backend canister, you can generate a new candid interface with

```bash
npm run generate
```

at any time. This is recommended before starting the frontend development server, and will be run automatically any time you run `dfx deploy`.

If you are making frontend changes, you can start a development server with

```bash
npm start
```

Which will start a server at `http://localhost:8080`, proxying API requests to the replica at port 4943.

### Note on frontend environment variables

If you are hosting frontend code somewhere without using DFX, you may need to make one of the following adjustments to ensure your project does not fetch the root key in production:

- set`DFX_NETWORK` to `ic` if you are using Webpack
- use your own preferred method to replace `process.env.DFX_NETWORK` in the autogenerated declarations
  - Setting `canisters -> {asset_canister_id} -> declarations -> env_override to a string` in `dfx.json` will replace `process.env.DFX_NETWORK` with the string in the autogenerated declarations
- Write your own `createActor` constructor

## Technical Implementation Details

### Core Token Implementation (`main.mo`)

#### ICRC-1/2 Compliance Layer
```motoko
public shared ({ caller }) func icrc1_transfer({...}) : async Result<TxIndex, TransferError>
public shared ({ caller }) func icrc2_approve({...}) : async Result<TxIndex, ApproveError>
public shared ({ caller }) func icrc2_transfer_from({...}) : async Result<TxIndex, TransferFromError>
```
These functions implement the core ICRC-1/2 standards, providing:
- Standard token transfer functionality
- Approval mechanism for third-party transfers
- Transfer-from capability for DEX integration

#### DEX Integration Layer
```motoko
public shared({ caller }) func addDex(dexPrincipal : Principal) : async Result<(), Text>
public shared({ caller }) func removeDex(dexPrincipal : Principal) : async Result<(), Text>
public query func isDex(principal : Principal) : async Bool
```
These functions manage DEX integration by:
- Maintaining a whitelist of approved DEX platforms
- Providing verification mechanisms for DEX transactions
- Enabling secure DEX interaction management

#### Tax System Implementation
```motoko
func calculateTax(amount : Tokens) : Tokens
func recordTaxTransaction(from : Account, amount : Tokens, tradeType : { #Buy; #Sell }, now : Nat64) : TxIndex
public query func getTaxRate() : async Nat
```
The tax system provides:
- Automated 5% tax calculation for DEX transactions
- Tax transaction recording and tracking
- Tax proceeds automatically sent to treasury account
- Support for both buy and sell transaction types

#### Treasury Management
```motoko
public query func getTreasury() : async Account
```
Enables:
- Centralized tax collection
- Treasury account management
- Fund distribution control

#### Transaction Archiving
```motoko
public query func icrc_oldest_transaction_id() : async ?Nat
public query func icrc_greatest_transaction_id() : async ?Nat
public query func icrc_transaction_by_index(index : Nat) : async ?Transaction
public query func icrc_get_transactions(GetTransactionsArgs : {...}) : async { transactions : [Transaction] }
```
Provides:
- Complete transaction history
- Efficient transaction querying
- Archive management for scalability

### Integration Points

#### KongSwap Integration (Planned)
Current implementation prepares for KongSwap integration through:
1. DEX Registry System
   - Ready for KongSwap principal registration
   - Built-in verification mechanism
   - Transaction type support

2. Tax Mechanism
   - Buy/Sell transaction type support
   - Automated tax calculation
   - Treasury integration

3. Transaction Processing
   - Support for complex DEX operations
   - Fee handling
   - Transaction validation

### Security Implementation

#### Access Control
```motoko
func isAnonymous(p : Principal) : Bool
```
Provides:
- Principal verification
- Anonymous transaction handling
- Security checks

#### Transaction Validation
```motoko
func validateSubaccount(s : ?Subaccount)
func validateMemo(m : ?Memo)
func checkTxTime(created_at_time : ?Timestamp, now : Timestamp) : Result<(), DeduplicationError>
```
Ensures:
- Transaction integrity
- Time-based validation
- Memo and subaccount validation

### Next Implementation Steps

1. KongSwap Integration
   - Implement KongSwap-specific adapter
   - Add liquidity pool integration
   - Develop swap validation system

2. Enhanced Security
   - Add rate limiting
   - Implement additional validation
   - Enhance DEX verification

3. Performance Optimization
   - Optimize transaction processing
   - Improve archive management
   - Enhance query performance
