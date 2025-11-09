# Implementation Plan for Token Transfer and Swap Features

## Overview
This document outlines the implementation plan for four key features:
1. Blacklist all canister addresses except pool and distribution canisters for ICRC1 transfers
2. Block distribution and pool canisters from receiving rewards
3. Burn 20% of ICG on every swap
4. Implement 5% tax on sell transactions

---

## Task 1: Blacklist All Canister Addresses (Except Pool & Distribution) in ICRC1 Transfers

### Objective
Prevent transfers to canister addresses except for the pool canister and indexer (distribution) canister.

### Implementation Details

#### Location: `src/backend/src/Token.mo`

#### Changes Required:

1. **Add Stable Variables** (after line ~176):
   ```motoko
   // Whitelist of allowed canister recipients for transfers
   stable var allowed_canister_recipients = Map.new<Principal, Bool>();
   stable var pool_canister_id : ?Principal = null;  // Store pool canister ID
   stable var distribution_canister_id : ?Principal = null;  // Store distribution (indexer) canister ID
   ```

2. **Add Helper Function** (after `is_registered_dex` function, ~line 305):
   ```motoko
   // Check if a principal is likely a canister (heuristic: blob size > 10 bytes typically indicates canister)
   // More reliably, we'll check against known canisters
   private func is_canister_principal(p : Principal) : Bool {
     // Canister principals typically have blob size > 10
     // User principals are usually smaller
     let blob = Principal.toBlob(p);
     blob.size() > 10
   };
   
   // Check if a canister principal is in the whitelist
   private func is_allowed_canister_recipient(p : Principal) : Bool {
     // Always allow pool and distribution canisters
     switch (pool_canister_id) {
       case (?pool) if (pool == p) return true;
       case (_) {};
     };
     switch (distribution_canister_id) {
       case (?dist) if (dist == p) return true;
       case (_) {};
     };
     // Check whitelist map
     switch (Map.get(allowed_canister_recipients, Map.phash, p)) {
       case (?true) true;
       case (_) false;
     };
   };
   ```

3. **Modify `icrc1_transfer` Function** (around line 416):
   Add validation before processing the transfer:
   ```motoko
   public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
     
     // Check if recipient is a canister principal
     if (is_canister_principal(args.to.owner)) {
       // Block if not in whitelist
       if (not is_allowed_canister_recipient(args.to.owner)) {
         return #Err(#GenericError {
           error_code = 403;
           message = "Transfers to canister addresses are not allowed except for pool and distribution canisters"
         });
       };
     };
     
     // Existing DEX tax logic continues...
     // ... rest of function
   }
   ```

4. **Add Admin Functions** (after treasury management functions, ~line 720):
   ```motoko
   // Configure allowed canister recipients
   public shared ({ caller }) func admin_set_pool_canister(pool : Principal) : async Bool {
     if(caller != owner){ D.trap("Unauthorized")};
     pool_canister_id := ?pool;
     // Automatically add to whitelist
     Map.set(allowed_canister_recipients, Map.phash, pool, true);
     return true;
   };
   
   public shared ({ caller }) func admin_set_distribution_canister(distribution : Principal) : async Bool {
     if(caller != owner){ D.trap("Unauthorized")};
     distribution_canister_id := ?distribution;
     // Automatically add to whitelist
     Map.set(allowed_canister_recipients, Map.phash, distribution, true);
     return true;
   };
   
   // Query functions
   public query func get_pool_canister() : async ?Principal {
     pool_canister_id
   };
   
   public query func get_distribution_canister() : async ?Principal {
     distribution_canister_id
   };
   ```

#### Testing:
- Test transfer to user principal (should work)
- Test transfer to pool canister (should work)
- Test transfer to distribution canister (should work)
- Test transfer to other canister (should fail)
- Test transfer from DEX with canister recipient (should fail if not whitelisted)

#### Migration Notes:
- On upgrade, existing pool and distribution canisters need to be configured
- Consider migration function to set existing canisters from Indexer canister

---

## Task 2: Block Distribution and Pool Canisters from Receiving Rewards

### Objective
Prevent the pool canister and indexer (distribution) canister from receiving ICP rewards during distribution.

### Implementation Details

#### Location: `src/backend/src/Indexer.mo`

#### Changes Required:

1. **Add Helper Function** (after `calculate_total_user_balances`, ~line 1252):
   ```motoko
   // Check if an account belongs to a blocked canister (pool or distribution)
   private func is_blocked_reward_recipient(account : Account) : Bool {
     let accountOwner = account.owner;
     
     // Block if account owner is the pool canister
     switch (pool_canister_id) {
       case (?pool) if (pool == accountOwner) return true;
       case (_) {};
     };
     
     // Block if account owner is the indexer (distribution) canister
     if (accountOwner == Principal.fromActor(this)) {
       return true;
     };
     
     false
   };
   ```

2. **Modify `distribute_rewards_impl` Function** (around line 1355):
   Update the loop that collects accounts with rewards:
   ```motoko
   for ((account, balance) in balances.entries()) {
     // Skip blocked recipients (pool and distribution canisters)
     if (is_blocked_reward_recipient(account)) {
       continue; // Skip this account
     };
     
     if (balance > 0) {
       // Calculate proportional ICP reward: (user_balance / total_balances) * available_ICP
       let icpReward = (balance * availableICP) / totalUserBalances;
       
       // Deduct fee from user's reward (they pay the fee, not us)
       // Only include rewards that are above threshold + fee (so user gets something after fee)
       if (icpReward > feePerTransfer + min_reward_threshold) {
         // User's net reward after fee deduction
         let userNetReward = icpReward - feePerTransfer;
         accountsWithRewards.add({ account = account; balance = balance; reward = userNetReward });
       };
     };
   };
   ```

3. **Update `get_rewards_preview` Function** (around line 1205):
   Add the same filtering:
   ```motoko
   for ((account, balance) in balances.entries()) {
     // Skip blocked recipients
     if (is_blocked_reward_recipient(account)) {
       continue;
     };
     
     if (balance > 0 and totalUserBalances > 0) {
       // Calculate proportional ICP reward using DistributionCalculations module
       let icpReward = DistributionCalculations.calculate_reward(balance, totalUserBalances, availableICP);
       tmp.add({ account = account; balance = balance; reward = icpReward });
     };
   };
   ```

4. **Update `calculate_total_user_balances` Function** (or create wrapper):
   We need to exclude blocked recipients from total balance calculation:
   ```motoko
   private func calculate_total_user_balances() : Nat {
     var total : Nat = 0;
     for ((account, balance) in balances.entries()) {
       // Exclude blocked recipients from total
       if (not is_blocked_reward_recipient(account)) {
         total += balance;
       };
     };
     total
   };
   ```

#### Testing:
- Verify pool canister account is excluded from reward distribution
- Verify indexer canister account is excluded from reward distribution
- Verify regular user accounts still receive rewards
- Verify total balances calculation excludes blocked accounts
- Test reward preview excludes blocked accounts

---

## Task 3: Burn 20% of ICG on Every Swap

### Objective
Automatically burn 20% of the ICG tokens being swapped, reducing total supply.

### Implementation Details

#### Location: `src/backend/src/Indexer.mo`

#### Changes Required:

1. **Add Stable Variable** (around line 44):
   ```motoko
   stable var burn_percentage_on_swap : Nat = 20; // 20% burn on swaps (configurable)
   ```

2. **Add Helper Function** (after `get_canister_ids`, ~line 698):
   ```motoko
   // Burn ICG tokens by transferring to minting account
   private func burn_icg_tokens(token : Principal, amount : Nat) : async Result.Result<Nat, Text> {
     let tokenSvc : Token = actor (Principal.toText(token));
     
     // Get minting account
     let mintingAccount = await tokenSvc.icrc1_minting_account();
     let burnAccount = switch (mintingAccount) {
       case (?acc) acc;
       case (null) return #err("Minting account not found");
     };
     
     // Transfer to minting account (this effectively burns the tokens)
     let indexerAccount : Account = {
       owner = Principal.fromActor(this);
       subaccount = null;
     };
     
     // Use icrc1_transfer to send to minting account (this is the burn mechanism)
     let transferResult = await tokenSvc.icrc1_transfer({
       from_subaccount = null;
       to = burnAccount;
       amount = amount;
       fee = null; // Fee handled separately
       memo = null;
       created_at_time = null;
     });
     
     switch (transferResult) {
       case (#Ok(txId)) #ok(txId);
       case (#Err(e)) {
         let errorText = switch (e) {
           case (#BadFee(_)) "Bad fee";
           case (#BadBurn(_)) "Bad burn";
           case (#InsufficientFunds(_)) "Insufficient funds";
           case (#Duplicate(_)) "Duplicate";
           case (#TemporarilyUnavailable) "Temporarily unavailable";
           case (#GenericError({error_code; message})) message;
           case (#TooOld) "Too old";
           case (#CreatedInFuture(_)) "Created in future";
         };
         #err("Burn failed: " # errorText);
       };
     };
   };
   ```

3. **Modify `swap_icg_for_icp_internal` Function** (around line 763):
   Add burn logic before the swap:
   ```motoko
   // Calculate swap amount (all available ICG)
   let swapAmount = icgBalance;
   
   // Calculate burn amount (20% of swap amount)
   let burnAmount = (swapAmount * burn_percentage_on_swap) / 100;
   let amountAfterBurn = swapAmount - burnAmount;
   
   // Burn 20% of ICG tokens
   if (burnAmount > 0) {
     let burnResult = await burn_icg_tokens(token, burnAmount);
     switch (burnResult) {
       case (#ok(txId)) {
         log_event(
           #Info({ message = "Burned " # Nat.toText(burnAmount) # " ICG tokens" }),
           ?("Burn transaction ID: " # Nat.toText(txId)),
           null
         );
       };
       case (#err(e)) {
         log_event(
           #SwapFailed({ error = "Burn failed: " # e }),
           ?("Attempted to burn: " # Nat.toText(burnAmount)),
           null
         );
         // Continue with swap even if burn fails (or return early?)
         // Decision: Log error but continue with swap
       };
     };
   };
   
   // Use remaining amount for swap
   let actualSwapAmount = amountAfterBurn;
   ```

4. **Update Swap Amount Calculations**:
   Replace `swapAmount` with `actualSwapAmount` in the rest of the function:
   ```motoko
   // Get quote (optional, for logging and slippage calculation)
   let quoteAmount = await get_swap_quote(pool, actualSwapAmount, swap_zero_for_one);
   
   // ... rest of swap logic uses actualSwapAmount instead of swapAmount
   ```

5. **Modify `swap` Function** (around line 929):
   Add similar burn logic for manual swaps:
   ```motoko
   // Validate preconditions and determine swap amount
   let swapAmount = switch (validate_swap_preconditions(direction, amount, balance, tokenInFee, threshold)) {
     case (#ok(amount)) {
       log_debug("Swapping amount: " # Nat.toText(amount));
       amount;
     };
     case (#err(msg)) {
       log_error("ERROR: " # msg);
       return #err(msg);
     };
   };
   
   // Apply burn only for ICG -> ICP swaps
   var actualSwapAmount = swapAmount;
   if (direction == #ICGToICP) {
     let burnAmount = (swapAmount * burn_percentage_on_swap) / 100;
     actualSwapAmount := swapAmount - burnAmount;
     
     if (burnAmount > 0) {
       let burnResult = await burn_icg_tokens(tokenInCanister, burnAmount);
       switch (burnResult) {
         case (#ok(txId)) {
           log_debug("Burned " # Nat.toText(burnAmount) # " ICG, TxID: " # Nat.toText(txId));
           log_event(
             #Info({ message = "Burned " # Nat.toText(burnAmount) # " ICG tokens on swap" }),
             ?("Burn transaction ID: " # Nat.toText(txId)),
             ?caller
           );
         };
         case (#err(e)) {
           log_error("Burn failed: " # e);
           // Continue with swap
         };
       };
     };
   };
   
   // Use actualSwapAmount for the rest of the swap
   ```

6. **Add Admin Function** (around line 450):
   ```motoko
   public shared ({ caller }) func admin_set_burn_percentage(percentage : Nat) : async () {
     assert_owner(caller);
     if (percentage > 100) {
       D.trap("Burn percentage cannot exceed 100%");
     };
     let oldPercentage = burn_percentage_on_swap;
     burn_percentage_on_swap := percentage;
     log_event(
       #ConfigChanged({
         setting = "burn_percentage_on_swap";
         oldValue = Nat.toText(oldPercentage);
         newValue = Nat.toText(percentage);
       }),
       null,
       ?caller
     );
   };
   ```

7. **Update Status Query** (around line 1093):
   Add burn percentage to status:
   ```motoko
   burnPercentageOnSwap : Nat;
   ```

#### Testing:
- Test swap with 100 ICG tokens, verify 20 ICG are burned and 80 ICG are swapped
- Verify burn transaction is recorded
- Test with very small amounts (edge case)
- Test burn failure scenario (insufficient balance for burn)
- Verify manual swap also applies burn
- Test admin function to change burn percentage

#### Notes:
- Consider if burn should happen before or after swap execution
- Decision: Burn first, then swap remaining amount (safer)

---

## Task 4: Implement 5% Tax on Sell Transactions

### Objective
Apply a 5% tax on all sell transactions (ICG -> ICP swaps). Note: There's already a 5% tax when DEX transfers tokens. This task ensures the tax is properly applied to sell swaps.

### Implementation Details

#### Current State Analysis:
- There's already a 5% tax mechanism in `Token.mo` when a registered DEX calls `icrc1_transfer`
- The tax is calculated as 5% of the transfer amount
- Tax goes to treasury account

#### Required Changes:

#### Option A: Enhance Existing DEX Tax (Recommended)
The existing tax system already handles this, but we need to ensure:
1. Pool canister is registered as DEX (already done in setup)
2. Tax is correctly calculated on swap transactions

#### Option B: Add Explicit Sell Tax in Swap Function

#### Location: `src/backend/src/Indexer.mo` (if we need explicit swap tax)

#### Changes Required:

1. **Add Stable Variable** (around line 44):
   ```motoko
   stable var sell_tax_percentage : Nat = 5; // 5% tax on sells (configurable)
   ```

2. **Modify Swap Logic to Account for Tax** (in `swap_icg_for_icp_internal`, ~line 763):
   The tax is already handled by the token canister when the pool calls `icrc1_transfer`.
   However, we need to ensure the swap amount accounts for the tax:
   
   ```motoko
   // When calculating swap amount, we need to account for:
   // 1. 20% burn (already handled in Task 3)
   // 2. 5% tax (handled by token canister when pool transfers)
   // So the actual amount available for user after swap = (swapAmount - burn) * 0.95
   ```

3. **Update Swap Calculation**:
   The tax is automatically applied by the token canister's `icrc1_transfer` when called by the registered DEX (pool).
   The user receives 95% of the amount (after burn), and 5% goes to treasury.

4. **Add Logging** (in swap functions):
   ```motoko
   log_event(
     #SwapExecuted({
       icgAmount = swapAmount;
       icpReceived = icpReceived;
     }),
     ?("Swapped via ICPSwap pool. Applied: 20% burn, 5% tax on sell"),
     null
   );
   ```

5. **Add Admin Function** (if tax percentage needs to be configurable):
   ```motoko
   public shared ({ caller }) func admin_set_sell_tax_percentage(percentage : Nat) : async () {
     assert_owner(caller);
     if (percentage > 100) {
       D.trap("Tax percentage cannot exceed 100%");
     };
     // Note: This would need to coordinate with Token canister tax settings
     sell_tax_percentage := percentage;
     log_event(
       #ConfigChanged({
         setting = "sell_tax_percentage";
         oldValue = Nat.toText(sell_tax_percentage);
         newValue = Nat.toText(percentage);
       }),
       null,
       ?caller
     );
   };
   ```

#### Verification Required:
1. **Verify Pool is Registered as DEX**:
   - Check that pool canister is registered via `admin_add_dex` in Token canister
   - This is already done in `setup_canisters.sh`

2. **Verify Tax Flow**:
   - When pool calls `icrc1_transfer` to send ICG to users, 5% tax should be applied
   - Tax should go to treasury (indexer canister account)
   - User should receive 95% - fees

3. **Documentation**:
   - Document that sell tax is handled by token canister's DEX tax mechanism
   - Document the interaction between burn (20%) and tax (5%)

#### Testing:
- Verify 5% tax is applied when pool transfers ICG (sell scenario)
- Verify tax goes to treasury account
- Verify user receives correct amount (95% - fees)
- Test with different swap amounts
- Verify tax is not applied on buy (ICP -> ICG)

#### Alternative Implementation (if tax needs to be in Indexer):
If we need explicit tax handling in the Indexer canister:

1. **Calculate Tax Before Swap**:
   ```motoko
   // For ICG -> ICP swaps
   if (direction == #ICGToICP) {
     let sellTax = (actualSwapAmount * sell_tax_percentage) / 100;
     let amountAfterTax = actualSwapAmount - sellTax;
     
     // Transfer tax to treasury
     // ... tax transfer logic
     
     // Use amountAfterTax for swap
   }
   ```

2. **Transfer Tax to Treasury**:
   ```motoko
   // Get treasury account from token canister or use indexer account
   let treasuryAccount : Account = {
     owner = Principal.fromActor(this);
     subaccount = null;
   };
   
   // Transfer tax amount to treasury
   let taxTransferResult = await tokenSvc.icrc1_transfer({
     from_subaccount = null;
     to = treasuryAccount;
     amount = sellTax;
     fee = null;
     memo = ?Text.encodeUtf8("Sell tax");
     created_at_time = null;
   });
   ```

#### Recommendation:
**Use Option A** (existing DEX tax mechanism) since:
- It's already implemented and working
- Centralizes tax logic in Token canister
- Ensures consistency across all DEX transfers
- Easier to maintain

If we need explicit control in Indexer, implement Option B.

---

## Implementation Order

1. **Task 1** (Canister Blacklist) - Highest priority for security
2. **Task 2** (Block Rewards) - Important for distribution fairness
3. **Task 3** (20% Burn) - Core deflationary mechanism
4. **Task 4** (5% Sell Tax) - Verify existing implementation

## Testing Strategy

### Unit Tests
- Test each helper function individually
- Test edge cases (zero amounts, max amounts, etc.)

### Integration Tests
- Test full swap flow with burn and tax
- Test reward distribution excluding blocked canisters
- Test transfer restrictions

### End-to-End Tests
- Create test script to verify all features work together
- Test upgrade scenarios
- Test configuration changes

## Migration Considerations

1. **Upgrade Hooks**:
   - Set default values for new stable variables
   - Migrate existing configurations

2. **Backward Compatibility**:
   - Ensure existing functionality continues to work
   - Add feature flags if needed

3. **Configuration**:
   - Document all new admin functions
   - Provide migration scripts for existing deployments

## Security Considerations

1. **Access Control**:
   - All admin functions must verify caller is owner
   - Use `assert_owner` helper function

2. **Input Validation**:
   - Validate percentages are within bounds (0-100)
   - Validate amounts are positive
   - Validate principal addresses

3. **Error Handling**:
   - Proper error messages
   - Graceful degradation (e.g., continue swap if burn fails with warning)

4. **Audit Trail**:
   - Log all configuration changes
   - Log all swap operations with burn amounts
   - Log blocked transfers

## Performance Considerations

1. **Gas Optimization**:
   - Minimize inter-canister calls
   - Batch operations where possible

2. **State Management**:
   - Use efficient data structures (HashMap for whitelist)
   - Consider state size for upgrades

## Documentation Updates

1. **README Updates**:
   - Document new features
   - Document configuration options
   - Document migration steps

2. **API Documentation**:
   - Document new admin functions
   - Document new query functions
   - Update status response structure

3. **User Documentation**:
   - Explain burn mechanism
   - Explain tax mechanism
   - Explain transfer restrictions

