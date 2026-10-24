# Token Canister — Security Audit & Fix Report

**Author:** Youssef (Software Engineer)

**File:** `src/backend/src/Token.mo`  

---
### Missing On-Chain Launch Time Enforcement (Front-Running Bot Vulnerability)

**The Problem:** The protocol relies entirely on a frontend UI countdown to gate the token launch. There is no time-based restriction enforced at the smart contract level (`Token.mo`). 

**The Impact:** CRITICAL. Front-running bots do not use the frontend. They monitor the DEX directly. The millisecond liquidity is added by the admin, bots can bypass the frontend UI completely and execute buy transactions, front-running all legitimate users who are waiting for the website countdown to finish.

---
### 1. [`is_canister_principal` Bypass (Line 318)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L318)

**The Problem:** The original code checked if a principal was a canister by verifying its length (`bytes.size() == 10`). This is incorrect according to the [official ICP Interface Specification](https://internetcomputer.org/docs/current/references/ic-interface-spec#principal). A malicious actor could deploy a bot canister with a principal length other than 10 bytes to bypass the bot-blocking system, while legitimate users with a 10-byte principal would be falsely blocked.

**The Impact:** Malicious bots with non-10-byte canister IDs could trade freely and bypass bot restrictions, while valid users could be wrongly locked out.

**The Fix:** Updated the check to inspect the final byte. The ICP specification defines that canister principals always end with `0x01`

```motoko
// BEFORE (wrong):
bytes.size() == 10

// AFTER (correct):
bytes.size() > 0 and bytes[bytes.size() - 1] == 0x01
```

---
### 2. [`icrc4_transfer_batch` Tax Bypass (Line 828)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L828)

**The Problem:** The `icrc4_transfer_batch` function was open to any caller. A DEX or bot could use it to perform multiple transfers in a single call, completely bypassing the tax logic and bot-blocking system in `icrc1_transfer`.

**The Impact:** A complete nullification of the protocol's economic model. Anyone could use this backdoor to transfer tokens tax-free and bypass bot restrictions.

**The Fix:** Restricted the function to the contract owner only.

```motoko
// AFTER — first line inside the function:
if (caller != owner) { D.trap("Batch transfers are restricted to the contract owner only.") };
```

---
### 3. [BUY-SIDE Pre-Transfer Tax Bypass Vulnerability (Fee Evasion & Improper Tax Ordering) (Lines 578–617)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L578-L617)

**The Problem:** During a DEX-to-User transfer, the user received their tokens first, and the tax was transferred to the treasury second. If the tax transfer failed (e.g., insufficient pool balance due to reentrancy), the user still got their funds but the protocol collected no tax.

**The Impact:** A total loss of protocol revenue. The protocol leaks funds to users without collecting the required tax, leading to financial drain.

**The Fix:** Implemented a "Tax-First" pattern. The 5% tax is transferred to the treasury before the user receives their funds. If the tax transfer fails, the entire operation aborts.

```motoko
// BEFORE (user gets paid first):
let user_result = await* transfer_to_user(...);
return await* transfer_tax(...);

// AFTER (tax collected first):
let _tax_result = await* transfer_tax(...);
return await* transfer_to_user(...);
```

---
### 4. [BUY-SIDE Wrong Return Value (Line 608)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L608)

**The Problem:** The function was returning the transaction ID (TX ID) of the tax transfer to the DEX, instead of the user's transfer. This caused the DEX to record the wrong TX ID in the user's swap history.

**The Impact:** The DEX records the wrong transaction ID, completely breaking the user's swap history UI and making on-chain auditing impossible.

**The Fix:** The function now correctly returns the user transfer's TX ID. The tax transfer result is intentionally ignored (`_tax_result`).

---
### 5. [SELL-SIDE Pre-Transfer Tax Bypass Vulnerability (Fee Evasion & Improper Tax Ordering) (Lines 643–677)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L643-L677)

**The Problem:** Same issue as the BUY-SIDE. The DEX pool received funds first, followed by the tax collection. A failure in the tax step meant the pool got funds without the protocol collecting its fee.

**The Impact:** The DEX pool receives the tokens while the protocol fails to collect its required tax, permanently losing revenue.

**The Fix:** Applied the "Tax-First" pattern. The treasury collects its tax before the DEX pool receives any tokens.

---
### 6. [SELL-SIDE Wrong Return Value (Line 672)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L672)

**The Problem:** Similar to Finding 3, the function returned the tax transfer's TX ID instead of the DEX pool transfer's TX ID.

**The Impact:** Corrupted swap history on the DEX, breaking the UI and making the on-chain audit trail unreliable.

**The Fix:** The function now correctly returns the DEX pool transfer's TX ID.

---

### 7. [`admin_set_indexer_account` Spoofing (Line 926)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L926)

**The Problem:** The indexer account is exempt from taxes. However, there was no check ensuring the assigned indexer was actually a canister. An admin could assign a regular user wallet as the indexer, giving it unlimited tax-free transfers.

**The Impact:** A compromised or malicious admin could grant any regular user wallet permanent tax-free transfer privileges, turning it into a tax evasion tool.

**The Fix:** Added a validation check to ensure the account owner is a canister principal.

```motoko
// AFTER — added before saving the account:
if (not is_canister_principal(account.owner)) {
  D.trap("Security Error: Indexer account owner must be a Canister, not a normal user identity.");
};
```

---

### 7. [`get_config` / `get_tax_config` Data Exposure (Lines 960, 1000)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L960)

**The Problem:** These public endpoints exposed the full list of registered DEXes, the indexer account, and the treasury account in a single call. This allowed bots to easily map the protocol's architecture.

**The Impact:** Attackers and bots are handed a complete, immediate map of the protocol's internal architecture, enabling targeted attacks on the treasury or specific DEX pools.

**The Fix:** Restricted both functions to the contract owner only.

```motoko
// BEFORE:
public query func get_config() ...

// AFTER:
public query ({ caller }) func get_config() ...
  if (caller != owner) { D.trap("Unauthorized") };
```

---
### 8. [`max_supply = null` (Line 47)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L47)

**The Problem:** There was no limit on the total token supply, allowing the owner to mint unlimited tokens. This is a significant Tokenomics risk.

**The Impact:** Infinite inflation risk. The admin could silently mint billions of tokens at any time, instantly crashing the token's value and destroying investor trust.

**The Fix:** Set a hard cap of 1 Billion tokens (with 8 decimal places).

```motoko
// BEFORE:
max_supply = null;

// AFTER:
max_supply = ?100_000_000_000_000_000; // 1 Billion tokens (8 decimals)
```

---
### 9. [`archiveControllers = null` (Line 67)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L67)

**The Problem:** When transaction volume grows, the ICRC-3 protocol automatically spawns background "Archive Canisters" to store historical block data. Originally, these archive canisters were created without registering the deployer as a controller (`archiveControllers = null`).

According to the [ICRC-3 Block Log Standard](https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-3#archive-node), the protocol automatically spawns Archive Nodes, which require proper controller configurations for maintenance

**The Impact:** If an archive canister required manual inspection, status checks, or emergency maintenance, the human admin (`_owner`) would be locked out from managing or upgrading it via the CLI/Terminal due to missing controller permissions.

**The Fix:** Updated configuration to explicitly register both the parent token canister (`this`) and the human owner (`_owner`) as direct co-controllers of all current and future archive canisters, guaranteeing full admin control and maintenance capability.

```motoko
// BEFORE:
archiveControllers = null;

// AFTER:
archiveControllers = ??[Principal.fromActor(this), _owner];
```

---
### 10. [`owner` vs `_owner` Dual Reference (Line 137)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L137)

**Assessment:** `_owner` is the immutable constructor parameter used for the `minting_account` ledger entry. `owner` is the mutable stable variable used for administrative access control. This separation is intentional.

**Decision:** No code change needed. Added a comment to `admin_update_owner` clarifying this design.

```motoko
// Note: minting_account address remains as originally set (by design).
// Ownership transfer only affects administrative access control.
```

---
##  INFO

### 11. [Tax Calculation Truncation (Line 261)](file:///home/ICG-Infinite-ICP-Glitch-/src/backend/src/Token.mo#L261)

**Assessment:** Motoko's integer division truncates fractions, meaning amounts below 20 e8s yield 0 tax.

**Why it's not a practical issue:** The network transfer fee is 10,000 e8s. No one will pay 10,000 e8s to transfer 19 e8s.

**Decision:** Accepted risk. Documented with a comment in `calculate_tax`.

```motoko
/// Note: Integer division truncates fractions (e.g., amounts < 20 yield 0 tax).
/// This is an accepted design decision since network transfer fees prevent such micro-transactions.
```

### 12. `admin_init`Access Control & Re-executability (Line 1083)

**The Problem:** The `admin_init` function caches token metadata (`icrc1`, `icrc4`, `icrc3`). Originally, it relied on a one-time boolean flag (`_init = false`) without a caller check.

**Risk Assessment (Low):** Because it was designed to execute only once and merely pre-cached metadata, the practical security risk was low — calling it early would simply register metadata harmlessly. However, missing caller verification is an anti-pattern, and the `_init` lock prevented admins from re-caching metadata after contract upgrades.

**The Fix:**

1. Added strict owner-only access control (`msg.caller != owner`).
2. Removed the one-time `_init` restriction, enabling the admin to safely re-trigger metadata caching whenever needed (e.g., following code upgrades or architecture updates).

```
motoko

// AFTER — owner restriction added, _init flag removed:

public shared(msg) func admin_init() : async () {

  if (msg.caller != owner) { D.trap("Unauthorized") };

  ignore icrc1().metadata();

  ignore icrc4().metadata();

  ignore icrc3().stats();

};
```
