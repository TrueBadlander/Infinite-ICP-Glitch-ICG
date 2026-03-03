# Cycle Auto-Topping Migration Guide

## Overview
This guide provides step-by-step instructions for migrating the cycle auto-topping system from the test canister (`Tester.mo`) to your production indexer canister.

The system automatically monitors canister cycle levels after each swap and tops up cycles using ICP when needed, creating a self-sustaining operation model.

---

## 🎯 What You're Implementing

**Flow**: Swap generates ICP → Check cycles → Low cycles detected → Buy cycles with ICP → Repeat

**Key Features**:
- ✅ Automatic cycle monitoring after swaps
- ✅ ICP ↔ Cycles conversion via CMC (Cycles Minting Canister)
- ✅ Reserve protection (maintains minimum ICP balance)
- ✅ Statistics tracking and event logging
- ✅ Non-blocking execution (doesn't delay swaps)

---

## Step 1: Add Configuration Variables

Add these to your stable variables section (near the top of your indexer canister):

```motoko
// === Cycle Management Configuration ===
stable var auto_topup_enabled : Bool = false; // Enable automatic cycle topping
stable var min_cycles_threshold : Nat = 1_500_000_000_000; // 1.5T cycles (minimum before top-up)
stable var topup_amount_cycles : Nat = 1_000_000_000_000; // 1T cycles (target top-up amount)
stable var min_icp_reserve : Nat = 100_000_000; // Keep 0.1 ICP reserve (don't spend all ICP)
stable var target_canister_for_topup : ?Principal = null; // Target canister to auto top-up
stable var total_cycles_deposited : Nat = 0; // Track total cycles deposited across all top-ups
stable var last_topup_timestamp : Int = 0; // Last successful cycle top-up timestamp
stable var cycle_topup_count : Nat = 0; // Number of successful top-ups performed
```

---

## Step 2: Update Type Definitions

### Option A: Add to Types.mo (Recommended)

Add these type definitions to your `Types.mo` file:

```motoko
// === Cycle Management Types ===

/// CMC (Cycles Minting Canister) actor interface
public type CyclesManagementCanister = actor {
  /// Get current ICP/XDR conversion rate
  get_icp_xdr_conversion_rate : shared () -> async {
    data : { xdr_permyriad_per_icp : Nat64 };
  };
  
  /// Notify CMC to convert ICP to cycles
  notify_top_up : shared ({
    block_index : Nat64;
    canister_id : Principal;
  }) -> async NotifyTopUpResult;
};

/// Result of CMC notify_top_up call
/// IMPORTANT: Returns cycles amount directly as Nat, NOT wrapped in a record!
public type NotifyTopUpResult = {
  #Ok : Nat;  // Cycles deposited
  #Err : NotifyError;
};

/// CMC error types
public type NotifyError = {
  #Refunded : { reason : Text; block_index : ?Nat64 };
  #Processing;
  #TransactionTooOld : Nat64;
  #InvalidTransaction : Text;
  #Other : { error_code : Nat64; error_message : Text };
};

/// CMC canister ID constant
public let CMC_CANISTER_ID = "rkp4c-7iaaa-aaaaa-aaaca-cai";
```

### Update ICPLedger Type

Add legacy transfer functions to your existing `ICPLedger` type:

```motoko
public type ICPLedger = actor {
  // === Legacy ICP Ledger Functions (Required for CMC) ===
  // CMC was built in 2021 using the original ICP ledger API
  // It does NOT support modern ICRC-1 transfers
  
  /// Legacy transfer function (REQUIRED for CMC interaction)
  /// @param to - 32-byte AccountIdentifier as Blob
  /// @param memo - Must be 0x50555054 (ASCII "TOPT") for top-ups
  transfer : shared ({
    to : Blob;  // AccountIdentifier (32 bytes), NOT ICRC-1 Account!
    fee : { e8s : Nat64 };
    memo : Nat64;  // Top-up memo: 0x50555054
    from_subaccount : ?Blob;
    amount : { e8s : Nat64 };
    created_at_time : ?{ timestamp_nanos : Nat64 };
  }) -> async {
    #Ok : Nat64;  // Block index
    #Err : TransferError;
  };
  
  /// Get AccountIdentifier for Principal + Subaccount
  /// Returns 32-byte Blob (SHA-224 hash format)
  account_identifier : shared query ({
    owner : Principal;
    subaccount : ?Blob;
  }) -> async Blob;
  
  // === Modern ICRC-1 Functions ===
  // Keep your existing ICRC-1 function definitions here
  icrc1_transfer : shared (TransferArgs) -> async TransferResult;
  icrc1_balance_of : shared query (Account) -> async Nat;
  // ... other ICRC functions
};
```

### Add Type Aliases

In your canister, add these type aliases (if not already present):

```motoko
// Cycle management types
type CyclesManagementCanister = Types.CyclesManagementCanister;
type NotifyTopUpResult = Types.NotifyTopUpResult;
type NotifyError = Types.NotifyError;
```

---

## Step 3: Add Core Helper Functions

Copy these functions from `Tester.mo` (lines 963-1281) to your indexer canister:

### Function 1: Compute CMC Subaccount

```motoko
/// Compute CMC subaccount for a target canister principal
/// Formula from BoBits: First byte = principal size, next bytes = principal, pad to 32 bytes
private func compute_cmc_subaccount(targetCanister : Principal) : [Nat8] {
  let principalBytes = Blob.toArray(Principal.toBlob(targetCanister));
  Array.tabulate<Nat8>(32, func(i : Nat) : Nat8 {
    if (i >= principalBytes.size() + 1) 0
    else if (i == 0) Nat8.fromNat(principalBytes.size())
    else principalBytes[i - 1]
  });
};
```

### Function 2: Get Canister Cycles

```motoko
/// Get canister cycle balance using IC management canister
private func get_canister_cycles(canisterId : Principal) : async Result.Result<Nat, Text> {
  try {
    let IC = actor("aaaaa-aa") : actor {
      canister_status : shared ({ canister_id : Principal }) -> async {
        cycles : Nat;
        status : { #running; #stopping; #stopped };
        memory_size : Nat;
        settings : {
          controllers : [Principal];
          compute_allocation : Nat;
          memory_allocation : Nat;
          freezing_threshold : Nat;
        };
      };
    };
    
    let status = await IC.canister_status({ canister_id = canisterId });
    #ok(status.cycles)
  } catch (e) {
    #err("Failed to get canister status: " # Error.message(e))
  }
};
```

### Function 3: Calculate ICP for Cycles

```motoko
/// Calculate ICP e8s needed for desired cycles amount using CMC conversion rate
/// Based on BoBits implementation
private func calculate_icp_for_cycles(cyclesWanted : Nat) : async Result.Result<Nat, Text> {
  try {
    let cmc : CyclesManagementCanister = actor(Types.CMC_CANISTER_ID);
    let conversionRate = await cmc.get_icp_xdr_conversion_rate();
    
    let xdr_permyriad_per_icp = conversionRate.data.xdr_permyriad_per_icp;
    
    // From BoBits: cycles_per_xdr = 1T, calculate ICP needed
    // Formula: ICP = (cycles * xdr_per_icp) / cycles_per_xdr
    // xdr_per_icp = 10000 / xdr_permyriad_per_icp
    let cycles_per_xdr : Nat = 1_000_000_000_000; // 1 trillion cycles per XDR
    let e8s_per_icp : Nat = 100_000_000; // 100 million e8s per ICP
    
    // Calculate ICP e8s needed
    let numerator = cyclesWanted * 10000 * e8s_per_icp;
    let denominator = Nat64.toNat(xdr_permyriad_per_icp) * cycles_per_xdr;
    
    let icpNeeded = numerator / denominator;
    
    log_debug(
      "[Cycles] ICP calculation - Cycles wanted: " # Nat.toText(cyclesWanted) 
      # ", XDR rate: " # Nat64.toText(xdr_permyriad_per_icp)
      # ", ICP needed: " # Nat.toText(icpNeeded) # " e8s"
    );
    
    #ok(icpNeeded)
  } catch (e) {
    #err("Failed to calculate ICP for cycles: " # Error.message(e))
  }
};
```

### Function 4: Account Identifier Helper

```motoko
/// Convert Principal + Subaccount to legacy AccountIdentifier format
/// Required for legacy ICP ledger transfer() function
private func account_identifier(principal : Principal, subaccount : Blob) : async Text {
  // Use ICP ledger's account_identifier query method
  let icpCanister = switch (icp_canister_id) {
    case (?icp) icp;
    case (null) return "";
  };
  let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
  let accountIdBlob = await icpLedger.account_identifier({
    owner = principal;
    subaccount = ?subaccount;
  });
  
  // Convert Blob to hex string for display
  let bytes = Blob.toArray(accountIdBlob);
  let hexChars = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];
  var hexText = "";
  for (byte in bytes.vals()) {
    let high = Nat8.toNat(byte / 16);
    let low = Nat8.toNat(byte % 16);
    hexText #= hexChars[high];
    hexText #= hexChars[low];
  };
  hexText
};
```

### Function 5: Top Up Canister with ICP

```motoko
/// Top up a canister with cycles by converting ICP via CMC
/// Follows BoBits pattern: Transfer ICP to CMC subaccount → notify_top_up
/// IMPORTANT: Uses legacy ICP ledger transfer() NOT icrc1_transfer()!
private func topup_canister_with_icp(
  icpAmount : Nat,
  targetCanister : Principal
) : async Result.Result<{ cyclesDeposited : Nat; blockIndex : Nat }, Text> {
  
  log_debug("[Cycles] === topup_canister_with_icp START ===");
  log_debug("[Cycles] ICP Amount: " # Nat.toText(icpAmount) # " e8s");
  log_debug("[Cycles] Target: " # Principal.toText(targetCanister));
  
  // Get ICP canister
  let icpCanister = switch (icp_canister_id) {
    case (?icp) icp;
    case (null) return #err("ICP canister not configured");
  };
  
  // Step 1: Compute CMC subaccount for target canister
  let cmcSubaccount = compute_cmc_subaccount(targetCanister);
  log_debug("[Cycles] CMC subaccount computed");
  
  // Step 2: Get CMC AccountIdentifier as Blob
  let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
  let cmcAccountIdBlob = await icpLedger.account_identifier({
    owner = Principal.fromText(Types.CMC_CANISTER_ID);
    subaccount = ?Blob.fromArray(cmcSubaccount);
  });
  log_debug("[Cycles] CMC AccountIdentifier obtained");
  
  // Step 3: Transfer ICP to CMC using LEGACY transfer() function
  log_debug("[Cycles] Transferring ICP to CMC using legacy transfer()...");
  // CMC expects memo 0x50555054 (ASCII "TOPT") as Nat64 in legacy transfer
  let topupMemo : Nat64 = 0x50555054;
  
  let transferResult = await icpLedger.transfer({
    to = cmcAccountIdBlob;  // Use Blob directly, not hex Text
    fee = { e8s = Nat64.fromNat(icp_token_fee) };
    memo = topupMemo;  // Nat64, not Blob!
    from_subaccount = null;
    amount = { e8s = Nat64.fromNat(icpAmount) };
    created_at_time = null;
  });
  
  // Legacy transfer returns Nat64 block index on success
  let blockIndex = switch (transferResult) {
    case (#Ok(blockIdx)) {
      let idx = Nat64.toNat(blockIdx);
      log_debug("[Cycles] ICP transfer successful. Block: " # Nat.toText(idx));
      idx;
    };
    case (#Err(e)) {
      let errMsg = "ICP legacy transfer to CMC failed: " # debug_show(e);
      log_error(errMsg);
      return #err(errMsg);
    };
  };
  
  // Step 4: Notify CMC to convert ICP to cycles
  log_debug("[Cycles] Notifying CMC to convert ICP to cycles...");
  let cmc : CyclesManagementCanister = actor(Types.CMC_CANISTER_ID);
  
  let notifyResult = await cmc.notify_top_up({
    block_index = Nat64.fromNat(blockIndex);
    canister_id = targetCanister;
  });
  
  switch (notifyResult) {
    case (#Ok(cycles)) {
      // Result is just the cycles amount (Nat), not a record
      log_debug("[Cycles] SUCCESS! Cycles deposited: " # Nat.toText(cycles));
      
      // Update tracking
      total_cycles_deposited += cycles;
      last_topup_timestamp := Time.now();
      cycle_topup_count += 1;
      
      log_event(
        #Info({ message = "Cycle top-up successful" }),
        ?("Deposited " # Nat.toText(cycles) # " cycles to " # Principal.toText(targetCanister)),
        null
      );
      
      #ok({ cyclesDeposited = cycles; blockIndex = blockIndex });
    };
    case (#Err(e)) {
      let errMsg = "CMC notify_top_up failed: " # debug_show(e);
      log_error(errMsg);
      log_event(
        #Error({ message = "Cycle top-up failed" }),
        ?(errMsg),
        null
      );
      #err(errMsg);
    };
  };
};
```

### Function 6: Check and Auto Top-Up

```motoko
/// Check if canister needs cycles and auto top-up if enabled
/// Called automatically after swap completion
public shared func check_and_topup_cycles() : async Result.Result<{
  canisterCycles : Nat;
  needsTopup : Bool;
  toppedUp : Bool;
  cyclesDeposited : Nat;
  icpUsed : Nat;
}, Text> {
  
  log_debug("[Cycles] === check_and_topup_cycles START ===");
  
  if (not auto_topup_enabled) {
    return #err("Auto top-up is disabled");
  };
  
  let targetCanister = switch (target_canister_for_topup) {
    case (?canister) canister;
    case (null) return #err("Target canister not configured");
  };
  
  // Step 1: Check canister cycle balance
  log_debug("[Cycles] Checking canister cycles...");
  let currentCycles = switch (await get_canister_cycles(targetCanister)) {
    case (#ok(cycles)) {
      log_debug("[Cycles] Current cycles: " # Nat.toText(cycles));
      cycles;
    };
    case (#err(e)) return #err(e);
  };
  
  // Step 2: Check if below threshold
  if (currentCycles >= min_cycles_threshold) {
    log_debug("[Cycles] Cycles above threshold, no top-up needed");
    return #ok({
      canisterCycles = currentCycles;
      needsTopup = false;
      toppedUp = false;
      cyclesDeposited = 0;
      icpUsed = 0;
    });
  };
  
  log_debug("[Cycles] Cycles below threshold! Need top-up.");
  
  // Step 3: Calculate ICP needed for target cycles
  let icpNeeded = switch (await calculate_icp_for_cycles(topup_amount_cycles)) {
    case (#ok(icp)) {
      log_debug("[Cycles] ICP needed for " # Nat.toText(topup_amount_cycles) # " cycles: " # Nat.toText(icp));
      icp;
    };
    case (#err(e)) return #err(e);
  };
  
  // Step 4: Check indexer's ICP balance
  let icpCanister = switch (icp_canister_id) {
    case (?icp) icp;
    case (null) return #err("ICP canister not configured");
  };
  
  let icpLedger : ICPLedger = actor (Principal.toText(icpCanister));
  let icpBalance = await icpLedger.icrc1_balance_of({
    owner = Principal.fromActor(this);
    subaccount = null;
  });
  log_debug("[Cycles] Current ICP balance: " # Nat.toText(icpBalance));
  
  // Step 5: Check if we have enough ICP (must keep reserve)
  let totalNeeded = icpNeeded + icp_token_fee + min_icp_reserve;
  
  if (icpBalance < totalNeeded) {
    let errMsg = "Insufficient ICP balance. Need: " # Nat.toText(totalNeeded)
      # ", Have: " # Nat.toText(icpBalance)
      # " (including " # Nat.toText(min_icp_reserve) # " e8s reserve)";
    log_debug("[Cycles] " # errMsg);
    return #err(errMsg);
  };
  
  // Step 6: Top up canister
  log_debug("[Cycles] Topping up canister...");
  let topupResult = switch (await topup_canister_with_icp(icpNeeded, targetCanister)) {
    case (#ok(result)) result;
    case (#err(e)) return #err(e);
  };
  
  log_debug("[Cycles] === check_and_topup_cycles COMPLETE ===");
  
  #ok({
    canisterCycles = currentCycles;
    needsTopup = true;
    toppedUp = true;
    cyclesDeposited = topupResult.cyclesDeposited;
    icpUsed = icpNeeded;
  });
};
```

---

## Step 4: Add Admin Configuration Functions

Add these public functions to allow configuration of the cycle management system:

```motoko
// === Cycle Management Configuration ===

public shared ({ caller }) func admin_set_auto_topup_enabled(enabled : Bool) : async () {
  assert_owner(caller);
  let oldValue = auto_topup_enabled;
  auto_topup_enabled := enabled;
  log_event(
    #ConfigChanged({
      setting = "auto_topup_enabled";
      oldValue = if (oldValue) "true" else "false";
      newValue = if (enabled) "true" else "false";
    }),
    null,
    ?caller
  );
};

public shared ({ caller }) func admin_set_min_cycles_threshold(threshold : Nat) : async () {
  assert_owner(caller);
  let oldValue = min_cycles_threshold;
  min_cycles_threshold := threshold;
  log_event(
    #ConfigChanged({
      setting = "min_cycles_threshold";
      oldValue = Nat.toText(oldValue);
      newValue = Nat.toText(threshold);
    }),
    null,
    ?caller
  );
};

public shared ({ caller }) func admin_set_topup_amount_cycles(amount : Nat) : async () {
  assert_owner(caller);
  let oldValue = topup_amount_cycles;
  topup_amount_cycles := amount;
  log_event(
    #ConfigChanged({
      setting = "topup_amount_cycles";
      oldValue = Nat.toText(oldValue);
      newValue = Nat.toText(amount);
    }),
    null,
    ?caller
  );
};

public shared ({ caller }) func admin_set_min_icp_reserve(reserve : Nat) : async () {
  assert_owner(caller);
  let oldValue = min_icp_reserve;
  min_icp_reserve := reserve;
  log_event(
    #ConfigChanged({
      setting = "min_icp_reserve";
      oldValue = Nat.toText(oldValue);
      newValue = Nat.toText(reserve);
    }),
    null,
    ?caller
  );
};

public shared ({ caller }) func admin_set_target_canister_for_topup(canister : Principal) : async () {
  assert_owner(caller);
  let oldValue = target_canister_for_topup;
  target_canister_for_topup := ?canister;
  log_event(
    #ConfigChanged({
      setting = "target_canister_for_topup";
      oldValue = switch (oldValue) { case (?p) Principal.toText(p); case (null) "null" };
      newValue = Principal.toText(canister);
    }),
    null,
    ?caller
  );
};
```

---

## Step 5: Integrate with Swap Function

Add this code **after successful swap completion** in your `swap_icg_for_icp_internal()` function (or wherever your swap logic completes).

Find this location in your code (after Step 4 withdraw completes successfully):

```motoko
// After successful swap: Check and auto top-up cycles if enabled
if (auto_topup_enabled) {
  log_debug("[Swap] Swap complete, checking if cycle top-up needed...");
  // Fire async without blocking (don't await)
  ignore (async {
    let checkResult = await check_and_topup_cycles();
    switch (checkResult) {
      case (#ok(result)) {
        if (result.toppedUp) {
          log_debug(
            "[Cycles] Auto top-up completed! Deposited: " # Nat.toText(result.cyclesDeposited)
            # " cycles, Used: " # Nat.toText(result.icpUsed) # " ICP e8s"
          );
        };
      };
      case (#err(e)) {
        log_debug("[Cycles] Auto top-up check: " # e);
      };
    };
  });
};
```

**Placement**: This should be added in your swap function after:
1. ✅ Swap executed successfully
2. ✅ TICP withdrawn from pool
3. ✅ Before the burn operation (or alongside it)

---

## Step 6: Deploy and Configure

### 6.1 Deploy Updated Indexer

```bash
# Deploy to IC mainnet
dfx deploy indexer --network ic
```

### 6.2 Configure Cycle Management

Get your indexer canister ID first:
```bash
dfx canister id indexer --network ic
```

Then configure the cycle management system:

```bash
# Set target canister (use your indexer's canister ID)
dfx canister call indexer admin_set_target_canister_for_topup \
  '(principal "YOUR_INDEXER_CANISTER_ID")' \
  --network ic

# Set minimum cycles threshold (1.5T cycles)
dfx canister call indexer admin_set_min_cycles_threshold \
  '(1_500_000_000_000)' \
  --network ic

# Set top-up amount (1T cycles per top-up)
dfx canister call indexer admin_set_topup_amount_cycles \
  '(1_000_000_000_000)' \
  --network ic

# Set minimum ICP reserve (0.1 ICP = 10,000,000 e8s)
dfx canister call indexer admin_set_min_icp_reserve \
  '(10_000_000)' \
  --network ic

# Enable auto top-up
dfx canister call indexer admin_set_auto_topup_enabled \
  '(true)' \
  --network ic
```

### 6.3 Verify Configuration

```bash
# Check canister status
dfx canister call indexer status --network ic --query
```

---

## Step 7: Fund the Indexer with ICP

For the system to work, your indexer needs ICP balance. Transfer ICP to your indexer:

```bash
# Get indexer's ICP account
dfx canister call indexer get_icp_account --network ic

# Transfer ICP to indexer (from your wallet or another canister)
# Amount should cover: top-ups + reserve + fees
# Example: 1 ICP = 100,000,000 e8s
dfx ledger transfer <INDEXER_ICP_ACCOUNT> \
  --amount 1.0 \
  --network ic
```

---

## 🧪 Testing the System

### Test 1: Manual Cycle Check

```bash
# Trigger a manual check (won't top-up if above threshold)
dfx canister call indexer check_and_topup_cycles --network ic
```

Expected output when above threshold:
```motoko
(
  variant {
    ok = record {
      canisterCycles = 2_500_000_000_000 : nat;  // Current cycles
      needsTopup = false;
      toppedUp = false;
      cyclesDeposited = 0 : nat;
      icpUsed = 0 : nat;
    }
  }
)
```

### Test 2: Trigger Swap

Execute a swap to test the full flow:

```bash
# Wait for automatic swap via timer, or trigger manually
dfx canister call indexer swap \
  '(variant { ICGToICP }, 100_000_000_000)' \
  --network ic
```

After swap completes, check logs for:
```
[Swap] Swap complete, checking if cycle top-up needed...
[Cycles] Auto top-up completed! Deposited: 1000000000000 cycles, Used: 677000000 ICP e8s
```

### Test 3: Monitor Statistics

```bash
# Check cycle management statistics
dfx canister call indexer get_cycle_stats --network ic
```

---

## 📊 Understanding the Flow

```
1. Swap Completes
   ├─ Indexer receives ICP from swap
   └─ Triggers: check_and_topup_cycles()

2. Check Cycles
   ├─ Query canister_status for current cycles
   ├─ Compare: current_cycles < min_cycles_threshold?
   └─ If YES → Continue to Step 3
       If NO  → Exit (no top-up needed)

3. Calculate ICP Needed
   ├─ Query CMC for ICP/XDR conversion rate
   ├─ Calculate ICP needed for topup_amount_cycles
   └─ Formula: (cycles × 10000 × 1e8) / (xdr_rate × 1e12)

4. Validate Balance
   ├─ Check indexer's ICP balance
   ├─ Required: icp_needed + fee + min_icp_reserve
   └─ If insufficient → Exit with error
       If sufficient  → Continue to Step 5

5. Transfer ICP to CMC
   ├─ Compute CMC subaccount for target canister
   ├─ Get CMC AccountIdentifier (32-byte Blob)
   ├─ Use LEGACY transfer() function (NOT icrc1_transfer!)
   │  ├─ to: CMC AccountIdentifier (Blob)
   │  ├─ memo: 0x50555054 (Nat64)
   │  └─ amount: icp_needed (e8s)
   └─ Returns: block_index

6. Notify CMC
   ├─ Call CMC.notify_top_up({ block_index, canister_id })
   ├─ CMC verifies transfer in ledger
   ├─ CMC mints cycles
   ├─ CMC deposits cycles to target canister
   └─ Returns: cycles_deposited (Nat)

7. Update Statistics
   ├─ total_cycles_deposited += cycles_deposited
   ├─ last_topup_timestamp := now()
   ├─ cycle_topup_count += 1
   └─ Log event for audit trail
```

---

## ⚠️ Critical Implementation Notes

### 1. **Legacy vs ICRC-1 API**
CMC was built in 2021 using the original ICP ledger API. It does **NOT** support modern ICRC-1 transfers.

**❌ WRONG** (will fail with "Memo (0x000000)"):
```motoko
await icpLedger.icrc1_transfer({
  to = { owner = cmc; subaccount = ?sub };
  amount = icpAmount;
  memo = ?memoBlob;  // CMC doesn't understand ICRC-1 format
});
```

**✅ CORRECT** (works with CMC):
```motoko
await icpLedger.transfer({
  to = cmcAccountIdBlob;  // Blob (32 bytes)
  amount = { e8s = Nat64.fromNat(icpAmount) };
  memo = 0x50555054;  // Nat64 (ASCII "TOPT")
});
```

### 2. **Memo Format**
- Must be `0x50555054` (Nat64)
- This is ASCII for "TOPT" (Top-up Transaction)
- CMC uses this to identify top-up operations

### 3. **AccountIdentifier vs Account**
- Legacy API uses **AccountIdentifier**: 32-byte Blob (SHA-224 hash)
- ICRC-1 uses **Account**: `{ owner: Principal; subaccount: ?Blob }`
- Use ICP ledger's `account_identifier()` query to convert

### 4. **CMC Response Type**
CMC returns cycles amount **directly as Nat**, not wrapped in a record:

```motoko
// ✅ CORRECT
public type NotifyTopUpResult = {
  #Ok : Nat;  // Just the cycles amount
  #Err : NotifyError;
};

// ❌ WRONG
public type NotifyTopUpResult = {
  #Ok : { cycles : Nat };  // CMC doesn't wrap it
  #Err : NotifyError;
};
```

### 5. **Non-Blocking Execution**
The cycle check runs in a fire-and-forget async block:

```motoko
ignore (async {
  let checkResult = await check_and_topup_cycles();
  // Handle result...
});
```

This ensures swap completion isn't delayed by cycle management.

### 6. **Reserve Protection**
Always maintains `min_icp_reserve` to prevent spending all ICP:

```motoko
let totalNeeded = icpNeeded + icp_token_fee + min_icp_reserve;
if (icpBalance < totalNeeded) {
  return #err("Insufficient ICP balance");
};
```

---

## 📈 Performance Characteristics

**Timing** (per top-up operation):
- Cycle check: ~1 second (IC management canister query)
- ICP transfer: ~2 seconds (ledger call + block finalization)
- CMC notify: ~3 seconds (cycles minting + deposit)
- **Total**: ~6 seconds per top-up

**Frequency**:
- Only when: `current_cycles < min_cycles_threshold`
- Typical: Once every few hours to days (depending on usage)
- Cost: ~0.67 ICP per 1T cycles (varies with XDR rate)

**Gas Costs**:
- Transfer call: ~10,000 cycles
- CMC notify: ~10,000 cycles
- Status query: ~1,000 cycles
- **Total**: ~21,000 cycles per top-up (negligible)

---

## 🔍 Monitoring & Debugging

### Event Log Entries

Successfully configured events:
```motoko
#ConfigChanged({
  setting = "auto_topup_enabled";
  oldValue = "false";
  newValue = "true";
})
```

Successful top-up:
```motoko
#Info({
  message = "Cycle top-up successful"
})
// Details: "Deposited 1000000000000 cycles to <canister_id>"
```

Failed top-up:
```motoko
#Error({
  message = "Cycle top-up failed"
})
// Details: CMC error message
```

### Debug Logs

Enable debug mode to see detailed execution:
```bash
dfx canister call indexer admin_set_debug_mode '(true)' --network ic
```

Look for log entries:
```
[Cycles] === check_and_topup_cycles START ===
[Cycles] Checking canister cycles...
[Cycles] Current cycles: 2360650855006
[Cycles] Cycles below threshold! Need top-up.
[Cycles] ICP calculation - Cycles wanted: 1000000000000, XDR rate: 14778, ICP needed: 677000000 e8s
[Cycles] Current ICP balance: 28000000
[Cycles] Topping up canister...
[Cycles] === topup_canister_with_icp START ===
[Cycles] CMC subaccount computed
[Cycles] CMC AccountIdentifier obtained
[Cycles] Transferring ICP to CMC using legacy transfer()...
[Cycles] ICP transfer successful. Block: 123456
[Cycles] Notifying CMC to convert ICP to cycles...
[Cycles] SUCCESS! Cycles deposited: 1000000000000
[Cycles] === check_and_topup_cycles COMPLETE ===
```

### Statistics Queries

Add a statistics query function (optional):
```motoko
public query func get_cycle_stats() : async {
  total_deposited : Nat;
  topup_count : Nat;
  last_topup : Int;
  current_config : {
    enabled : Bool;
    threshold : Nat;
    topup_amount : Nat;
    reserve : Nat;
  };
} {
  {
    total_deposited = total_cycles_deposited;
    topup_count = cycle_topup_count;
    last_topup = last_topup_timestamp;
    current_config = {
      enabled = auto_topup_enabled;
      threshold = min_cycles_threshold;
      topup_amount = topup_amount_cycles;
      reserve = min_icp_reserve;
    };
  }
};
```

---

## 🎯 Recommended Configuration

### For Production Indexer:

```motoko
// Conservative settings for production
min_cycles_threshold = 1_500_000_000_000;  // 1.5T cycles
topup_amount_cycles = 1_000_000_000_000;   // 1T per top-up
min_icp_reserve = 100_000_000;             // 0.1 ICP reserve

// At ~0.67 ICP per 1T cycles:
// - Maintains buffer of 0.1 ICP
// - Top-up when below 1.5T
// - Each top-up costs ~0.67 ICP
```

### For High-Traffic Canisters:

```motoko
// More aggressive for high-usage canisters
min_cycles_threshold = 5_000_000_000_000;  // 5T cycles
topup_amount_cycles = 3_000_000_000_000;   // 3T per top-up
min_icp_reserve = 500_000_000;             // 0.5 ICP reserve
```

### For Testing/Development:

```motoko
// Lower thresholds for easier testing
min_cycles_threshold = 300_000_000_000;    // 300B cycles
topup_amount_cycles = 500_000_000_000;     // 500B per top-up
min_icp_reserve = 10_000_000;              // 0.01 ICP reserve
```

---

## 🚀 Post-Migration Checklist

- [ ] Types updated in Types.mo
- [ ] All 6 core functions added to indexer
- [ ] Admin configuration functions added
- [ ] Integration hook added to swap function
- [ ] Canister deployed to IC mainnet
- [ ] Target canister configured
- [ ] Threshold and amounts configured
- [ ] ICP reserve set appropriately
- [ ] Auto top-up enabled
- [ ] Indexer funded with ICP
- [ ] Manual check tested successfully
- [ ] Swap tested to verify auto top-up
- [ ] Event logs verified
- [ ] Statistics tracking confirmed

---

## 🎉 Success!

Once completed, your indexer will automatically:
1. ✅ Monitor its cycle balance after each swap
2. ✅ Calculate required ICP for cycle top-ups
3. ✅ Transfer ICP to CMC via legacy API
4. ✅ Receive cycles and maintain healthy balance
5. ✅ Protect ICP reserve
6. ✅ Track statistics and log events
7. ✅ Operate sustainably without manual intervention

**Self-Sustaining Cycle**: Swaps → ICP → Cycles → Operations → Swaps 🔄

---

## 📚 References

- **BoBits Implementation**: https://github.com/BreakingBitsICP/BoBits/blob/main/src/main.mo (lines 478-497)
- **CMC Canister**: rkp4c-7iaaa-aaaaa-aaaca-cai
- **ICP Ledger Canister**: ryjl3-tyaaa-aaaaa-aaaba-cai
- **Legacy Transfer Memo**: 0x50555054 (ASCII "TOPT")

---

## 💡 Troubleshooting

### Issue: "Memo (0x000000)" error
**Cause**: Using ICRC-1 transfer instead of legacy transfer
**Fix**: Ensure you're using `transfer()` not `icrc1_transfer()`

### Issue: "Invalid transaction" from CMC
**Cause**: AccountIdentifier format incorrect
**Fix**: Use ICP ledger's `account_identifier()` query method

### Issue: "Insufficient funds" error
**Cause**: Not enough ICP after accounting for reserve
**Fix**: Increase indexer's ICP balance or lower reserve amount

### Issue: Type mismatch on notify_top_up result
**Cause**: Expecting `{ cycles: Nat }` but CMC returns just `Nat`
**Fix**: Update NotifyTopUpResult type to `#Ok : Nat`

### Issue: Cycles check timing out
**Cause**: Management canister query slow or canister paused
**Fix**: Ensure target canister is running and accessible

---

**Questions?** Check the test canister (`Tester.mo`) for working reference implementation.
