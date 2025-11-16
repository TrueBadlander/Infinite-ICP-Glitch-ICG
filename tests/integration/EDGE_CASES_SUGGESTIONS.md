# Edge Case Test Suggestions

This document outlines additional edge cases to test for the 5% swap tax system.

## Current Coverage
- ✅ Swap without DEX registration (no tax applied)

## Suggested Edge Cases

### 1. **Amount Boundary Cases**

#### 1.1 Very Small Amounts (Near Fee Threshold)
**Test**: Swap with amount just above/below the transfer fee
- Amount = `transfer_fee + 1` (should work but tax might round to 0)
- Amount = `transfer_fee * 2` (minimum for tax to be meaningful)
- Amount = `transfer_fee` (should fail - insufficient for fees)

**Why**: Tests tax calculation when `tax_gross < transfer_fee` (should result in `tax_net = 0`)

#### 1.2 Zero Amount
**Test**: Attempt swap with `amount = 0`
- Should fail with appropriate error
- Verify no tax collected

**Why**: Boundary condition - ensures system rejects invalid inputs

#### 1.3 Maximum Allowance
**Test**: Swap with very large amount (e.g., user's entire balance)
- Verify tax calculation doesn't overflow
- Verify treasury receives correct 5% tax

**Why**: Tests system with maximum realistic values

### 2. **Allowance Edge Cases**

#### 2.1 Insufficient Allowance
**Test**: Approve less than required (`amount + 2*fee`)
- Approve exactly `amount` (missing fees)
- Approve `amount + fee` (missing one fee)
- Verify swap fails with `InsufficientAllowance` error

**Why**: Ensures proper allowance validation before swap

#### 2.2 Exact Allowance Boundary
**Test**: Approve exactly `amount + 2*fee` (minimum required)
- Verify swap succeeds
- Verify tax is still collected correctly

**Why**: Tests boundary condition for allowance calculation

#### 2.3 Allowance Expiration
**Test**: Set allowance with `expires_at` in the past
- Attempt swap after expiration
- Verify swap fails appropriately

**Why**: Tests ICRC-2 allowance expiration logic

### 3. **Balance Edge Cases**

#### 3.1 Insufficient Balance
**Test**: Attempt swap when user balance < `amount + fees`
- Verify swap fails with `InsufficientFunds` error
- Verify no tax collected

**Why**: Ensures proper balance checks before tax calculation

#### 3.2 Balance Exactly Equal to Required
**Test**: User balance = `amount + 2*fee` exactly
- Verify swap succeeds
- Verify user balance goes to 0 after swap

**Why**: Tests edge case where user spends entire balance

### 4. **Tax Calculation Edge Cases**

#### 4.1 Tax Rounds to Zero
**Test**: Very small amount where `tax_gross < transfer_fee`
- Amount where 5% = 5000 (less than fee of 10000)
- Verify `tax_net = 0` (tax_gross - fee would be negative)
- Verify swap still succeeds (no tax collected)

**Why**: Tests the logic: `if (tax_gross > transfer_fee) tax_net = tax_gross - fee else 0`

#### 4.2 Tax Exactly Equal to Fee
**Test**: Amount where `tax_gross = transfer_fee` exactly
- Verify `tax_net = 0` (tax_gross - fee = 0)
- Verify swap succeeds with no tax collected

**Why**: Boundary condition for tax calculation

#### 4.3 Tax Calculation Precision
**Test**: Amounts that don't divide evenly by 20 (5% = 1/20)
- Amount = 10000001 (5% = 500000.05, should round)
- Verify tax calculation handles rounding correctly

**Why**: Tests integer division precision in tax calculation

### 5. **Transfer Destination Edge Cases**

#### 5.1 Transfer to Treasury (Skip Tax)
**Test**: DEX transfers directly to treasury account
- Use `icrc1_transfer` from DEX to treasury
- Verify `should_skip_tax_for_dex_transfer` returns true
- Verify no tax collected (treasury balance unchanged)

**Why**: Tests the skip logic for treasury transfers

#### 5.2 Transfer to Indexer (Skip Tax)
**Test**: DEX transfers directly to indexer account
- Use `icrc1_transfer` from DEX to indexer
- Verify `should_skip_tax_for_dex_transfer` returns true
- Verify no tax collected

**Why**: Tests the skip logic for indexer transfers

#### 5.3 Transfer to Self
**Test**: User transfers to their own account
- Verify behavior (should this be allowed? taxed?)
- Check if tax applies to self-transfers

**Why**: Edge case in transfer logic

### 6. **DEX Registration Edge Cases**

#### 6.1 Multiple DEX Registrations
**Test**: Register multiple pool canisters as DEX
- Verify all registered DEXs can collect tax
- Verify unregistered canisters cannot collect tax

**Why**: Tests DEX registry management

#### 6.2 DEX Registration During Swap
**Test**: Remove DEX registration, start swap, re-register during swap
- Verify swap behavior (should use registration state at start)

**Why**: Tests consistency during concurrent operations

### 7. **Treasury Configuration Edge Cases**

#### 7.1 Treasury Not Set
**Test**: Unset treasury_account (set to null)
- Attempt swap from registered DEX
- Verify swap fails with "Treasury not set" error

**Why**: Tests the `treasury_account != null` check

#### 7.2 Treasury Account Changed Mid-Test
**Test**: Change treasury account between swaps
- Verify tax goes to new treasury
- Verify old treasury doesn't receive tax

**Why**: Tests treasury account update behavior

### 8. **Direct Transfer Edge Cases (Not Swaps)**

#### 8.1 Direct icrc1_transfer from DEX
**Test**: DEX calls `icrc1_transfer` directly (not via swap)
- Transfer from DEX to user
- Verify 5% tax is collected
- Verify treasury receives tax

**Why**: Tests tax on direct transfers, not just swaps

#### 8.2 Direct icrc2_transfer_from from DEX
**Test**: DEX calls `icrc2_transfer_from` directly
- Transfer from user to another user via DEX
- Verify 5% tax is collected
- Verify treasury receives tax

**Why**: Tests tax on direct transfer_from calls

### 9. **Concurrent Operation Edge Cases**

#### 9.1 Multiple Sequential Swaps
**Test**: Perform 10 swaps in sequence
- Verify tax accumulates correctly (10 * 5% = 50% total)
- Verify treasury balance increases by sum of all taxes
- Verify user balance decreases correctly

**Why**: Tests tax accumulation over multiple operations

#### 9.2 Rapid Approval Updates
**Test**: Update allowance multiple times quickly
- Approve amount A
- Immediately approve amount B
- Attempt swap
- Verify correct allowance is used

**Why**: Tests allowance state consistency

### 10. **Error Handling Edge Cases**

#### 10.1 Non-DEX Canister Attempting transfer_from
**Test**: Unregistered canister calls `icrc2_transfer_from`
- Verify transfer fails or tax is not applied
- Check error message

**Why**: Tests security - only registered DEXs should collect tax

#### 10.2 Invalid Principal
**Test**: Attempt swap with invalid canister principal
- Verify appropriate error handling

**Why**: Tests input validation

### 11. **Fee Calculation Edge Cases**

#### 11.1 Amount Insufficient for Fees
**Test**: Amount where `total_required > args.amount`
- Amount = `2 * transfer_fee` (just enough for fees, nothing for user)
- Verify swap fails with "Transfer amount insufficient for fees"

**Why**: Tests the validation: `if (total_required > args.amount) D.trap(...)`

#### 11.2 Fee Calculation with Tax
**Test**: Verify fee is deducted from both user_net and tax_net
- Calculate expected: `user_net = user_gross - fee`, `tax_net = tax_gross - fee`
- Verify actual transfers match expected

**Why**: Ensures fees are properly accounted for in both transfers

### 12. **Integration Edge Cases**

#### 12.1 Swap tICP → ICG → tICP (Round Trip)
**Test**: Complete round trip swap
- Swap tICP → ICG (tax on tICP)
- Swap ICG → tICP (tax on ICG)
- Verify both taxes collected correctly
- Verify user ends with less than started (due to 2 taxes + fees)

**Why**: Tests full swap cycle with tax on both directions

#### 12.2 Swap with Different Token Pairs
**Test**: If multiple pools exist, test tax on different token swaps
- Verify tax applies consistently across different pools

**Why**: Tests tax system with different DEX contexts

## Implementation Priority

### High Priority (Core Functionality)
1. Very Small Amounts (4.1)
2. Insufficient Allowance (2.1)
3. Tax Rounds to Zero (4.1)
4. Transfer to Treasury/Indexer (5.1, 5.2)
5. Treasury Not Set (7.1)
6. Amount Insufficient for Fees (11.1)

### Medium Priority (Boundary Conditions)
7. Exact Allowance Boundary (2.2)
8. Tax Exactly Equal to Fee (4.2)
9. Multiple Sequential Swaps (9.1)
10. Direct icrc1_transfer from DEX (8.1)

### Low Priority (Rare Scenarios)
11. Allowance Expiration (2.3)
12. Transfer to Self (5.3)
13. DEX Registration During Swap (6.2)
14. Rapid Approval Updates (9.2)

## Test Structure Recommendation

Organize tests into separate files:
- `test_edge_cases_amounts.sh` - Amount boundary tests
- `test_edge_cases_allowance.sh` - Allowance tests
- `test_edge_cases_tax_calculation.sh` - Tax calculation edge cases
- `test_edge_cases_transfers.sh` - Direct transfer tests
- `test_edge_cases_configuration.sh` - Configuration edge cases
- `test_edge_cases_integration.sh` - Integration scenarios

