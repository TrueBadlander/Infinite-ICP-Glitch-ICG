**Author:** Youssef (Software Engineer)
**Network:** IC Mainnet  

---
## Canister IDs

| Canister           | Mainnet ID                    |
| ------------------ | ----------------------------- |
| **Token (ICG)**    | `5r7wr-syaaa-aaaae-agydq-cai` |
| **Indexer**        | `44rs7-5qaaa-aaaae-agyea-cai` |
| **ICPSwap Pool**   | `hb6n5-vyaaa-aaaar-qcaga-cai` |
| **ICP Ledger**     | `ryjl3-tyaaa-aaaaa-aaaba-cai` |
| **ICPSwap Router** | `3xwpq-ziaaa-aaaah-qcn4a-cai` |

**Candid UI:**
- Token: https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=5r7wr-syaaa-aaaae-agydq-cai
- Indexer: https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=44rs7-5qaaa-aaaae-agyea-cai

---
##  Deployment — Step by Step

### Phase 1: Wallet & Cycles Setup

**Get ledger Account ID:**
```bash
dfx ledger account-id
acfa2e4819e61672226eb930d419b8cc6bb6f357104124c21d771663e054879f
```

**Check initial ICP balance:**
```bash
dfx ledger --network ic balance
9.99565890 ICP
```

**First canister creation attempt (FAILED — not enough cycles):**
```bash
dfx ledger --network ic create-canister $(dfx identity get-principal) --amount 0.3
Transfer sent at block height 37571451
Using transfer at block height 37571451
Refunded at block height 37571456 with message: 
Creating canister in subnet qdvhd-os4o2-zzrdw-xrcv4-gljou-eztdp-bj326-e6jgr-tkhuc-ql6v2-yqe 

failed with code 4: Creating a canister requires a fee of 500_000_000_000 that is deducted from the canister\'s initial balance but only 476_010_000_000 cycles were received with the create_canister request.

Try sending more cycles with the request. See documentation: 

https://docs.internetcomputer.org/references/execution-errors#create-canister-not-enough-cycles
```

**Second attempt (SUCCESS):**
```bash
dfx ledger --network ic create-canister $(dfx identity get-principal) --amount 0.4
Transfer sent at block height 37571498
Using transfer at block height 37571498
Canister created with id: "w422x-haaaa-aaaad-agvoq-cai"
```

**Convert ICP to Cycles:**
```bash
dfx cycles convert --amount 0.4 --network ic
Transfer sent at block height 37572829
Using transfer at block height 37572829
Account was topped up with 634_520_000_000 cycles! New balance is 634_420_000_000 cycles.

dfx cycles convert --amount 0.5 --network ic
Transfer sent at block height 37573113
Using transfer at block height 37573113
Account was topped up with 792_100_000_000 cycles! New balance is 1_017_920_000_000 cycles.
```

---
### Phase 2: Create Canisters on Mainnet

**Create Token canister:**
```bash
dfx canister create token --network ic --with-cycles 600000000000
created-at-time for canister token is 1784826316885701494.
token canister created on network ic with canister id: 5r7wr-syaaa-aaaae-agydq-cai
```

**Create Indexer canister:**
```bash
dfx canister create indexer --network ic --with-cycles 600000000000
created-at-time for canister indexer is 1784826401013520477.
indexer canister created on network ic with canister id: 44rs7-5qaaa-aaaae-agyea-cai
```

**Deposit cycles into each canister:**
```bash
dfx canister deposit-cycles 400000000000 token --network ic
Depositing 400000000000 cycles onto token
Deposited 400000000000 cycles, updated balance: 497_190_576_361 cycles

dfx canister deposit-cycles 400000000000 indexer --network ic
Depositing 400000000000 cycles onto indexer
Deposited 400000000000 cycles, updated balance: 499_994_084_538 cycles
```

---

### Phase 3: Deploy Code to Canisters

```bash
dfx deploy indexer --network ic
Installed code for canister token, with canister ID 5r7wr-syaaa-aaaae-agydq-cai
Deployed canisters.
URLs:
  Backend canister via Candid interface:
    indexer: https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=44rs7-5qaaa-aaaae-agyea-cai
    token: https://a4gq6-oaaaa-aaaab-qaa4q-cai.raw.icp0.io/?id=5r7wr-syaaa-aaaae-agydq-cai
```

**Remaining balances after deployment:**
```bash
dfx ledger --network ic balance
8.19465890 ICP

dfx cycles --network ic balance
0.218 TC (trillion cycles).
```

---
### Phase 4: Token Admin Setup

**Initialize token metadata:**
```bash
dfx canister call token admin_init --network ic
()
```

**Set Indexer as the tax-exempt account:**
```bash
dfx canister call token admin_set_indexer_account '(record { owner = principal "44rs7-5qaaa-aaaae-agyea-cai"; subaccount = null })' --network ic
(true)
```

**Set Treasury (tax revenue destination = Indexer):**
```bash
dfx canister call token admin_set_treasury '(record { owner = principal "44rs7-5qaaa-aaaae-agyea-cai"; subaccount = null })' --network ic
(true)
```

---

### Phase 5: Minting Tokens

> **⚠️ Important:** Under ICRC-1 standard, the Minting Account (admin) cannot hold a balance itself. Tokens must be minted to a different account (e.g., Plug Account 2).

**Mint 10 Million ICG tokens:**
```bash
dfx canister call token mint '(record { 
  to = record { 
    owner = principal "REDACTED-PRINCIPAL"; 
    subaccount = null 
  }; 
  amount = 1_000_000_000_000_000 : nat; 
  memo = null; 
  created_at_time = null 
})' --network ic
```

**Verify balance:**
```bash
dfx canister call token icrc1_balance_of '(record { 
  owner = principal "REDACTED-PRINCIPAL"; 
  subaccount = null 
})' --network ic
```

---

### Phase 6: Opening the Liquidity Pool on ICPSwap

**Steps performed on app.icpswap.com:**

| #   | Step                                 | Status | Notes                           |
| --- | ------------------------------------ | ------ | ------------------------------- |
| 1   | Select Tokens (ICP + ICG)            | ✅      | Used canister ID to find ICG    |
| 2   | Set Starting Price (1 ICP = 10M ICG) | ✅      |                                 |
| 3   | Approve Token Spend                  | ✅      |                                 |
| 4   | **Create Pool**                      | ✅      | **5 ICP fee — one-time only**   |
| 5   | Transfer ICG to Pool Router          | ✅      | 10M tokens transferred          |
| 6   | Deposit ICG into Pool                | ❌ → ✅  | Failed first due to Bot Blocker |

---
###  Handling the Bot Blocker during Pool Creation

**What happened:**
When ICPSwap's Pool Canister tried to call `icrc1_transfer` to confirm the deposit, our token canister identified it as an unregistered canister and rejected it with:
```
D.trap("Canister transfers not permitted - caller must be a registered DEX")
```

This protection lives at **line 524** in `Token.mo`:
```motoko
if (bot_blocking_enabled and is_canister_principal(caller) and not is_registered_dex(caller)) {
  D.trap("Canister transfers not permitted - caller must be a registered DEX");
};
```

**The Fix:**

**💡 Why did we disable it first instead of just registering the pool directly?** In theory, you can add any ID to the DEX registry while the Bot Blocker is active. However, in this specific case of creating the first liquidity pool, ICPSwap generates the new Pool Canister ID dynamically _during_ the transaction. We couldn't register the ID in advance because we didn't know it yet! Disabling the blocker allowed ICPSwap to successfully create the pool and deposit the initial liquidity, so we could then grab the new ID, register it, and turn the protection back on.

**Step 1 — Temporarily disable the Bot Blocker:**
```bash
dfx canister call token admin_set_bot_blocking '(false)' --network ic
# Result: (true) ✅ — Blocker disabled

**Author:** Youssef (Engineering Lead)
**Date:** September 2026

```

**Step 3 — Register Canisters in the DEX Registry:**
```bash
# 1. Register the Pool Canister (Essential for ICPSwap liquidity)
dfx canister call token admin_add_dex '(principal "hb6n5-vyaaa-aaaar-qcaga-cai")' --network ic
# Result: (true) ✅

# 2. Register the Indexer Canister (Essential so it can sell tax ICG to distribute rewards)
dfx canister call token admin_add_dex '(principal "44rs7-5qaaa-aaaae-agyea-cai")' --network ic
# Result: (true) ✅

# 3. Register the ICP Ledger Canister (Precautionary for cross-canister calls)
dfx canister call token admin_add_dex '(principal "ryjl3-tyaaa-aaaaa-aaaba-cai")' --network ic
# Result: (true) ✅

# 4. Register the ICPSwap SwapRouter Canister (Essential for users to swap on the frontend)
dfx canister call token admin_add_dex '(principal "3xwpq-ziaaa-aaaah-qcn4a-cai")' --network ic
# Result: (true) ✅
```

**Step 4 — Re-enable the Bot Blocker:**
```bash
dfx canister call token admin_set_bot_blocking '(true)' --network ic
# Result: (true) ✅ — Protection restored
```

---
### Phase 7: Link Indexer to Other Canisters

```bash
# Tell the Indexer which Token canister to watch
dfx canister call indexer admin_set_token '(principal "5r7wr-syaaa-aaaae-agydq-cai")' --network ic

# Tell the Indexer which Pool canister to watch
dfx canister call indexer admin_set_pool_canister '(principal "hb6n5-vyaaa-aaaar-qcaga-cai")' --network ic

# Tell the Indexer the official ICP Ledger Canister (for distributing rewards)
dfx canister call indexer admin_set_icp_canister '(principal "ryjl3-tyaaa-aaaaa-aaaba-cai")' --network ic
```

---
### Phase 8: Indexer Configuration & Automation

After setting up the tokens and the pool, we configured the Indexer parameters and started the automated background timers.

**Start the Automation Timers:**
```bash
# Start syncing user balances (runs every 3 mins)
dfx canister call indexer admin_start_balance_sync_timer '()' --network ic

# Start the automated swap logic (selling ICG tax for ICP) (runs every 3 mins)
dfx canister call indexer admin_start_swap_timer '()' --network ic

# Start the reward distribution logic (runs every 2 mins)
dfx canister call indexer admin_start_distribution_timer '()' --network ic

# Start monitoring cycle balances (runs every 60 seconds)
dfx canister call indexer admin_start_token_cycle_timer '()' --network ic
```

**Configure Indexer Economic Parameters:**
```bash
dfx canister call indexer admin_set_auto_topup_enabled '(true)' --network ic
dfx canister call indexer admin_set_max_payout_per_account '(1000000)' --network ic  # 0.01 ICP max per account per tick
dfx canister call indexer admin_set_icp_reserve_threshold '(5000000)' --network ic # 0.05 ICP min reserve
```

---
##  Monitoring & Verification Commands

```bash
# Verify Bot Blocker status
dfx canister call token get_bot_blocking_status '()' --network ic

# Failed command we tried:
# dfx canister call token get_token_info '()' --network ic -> Error (method not found)

# Check Treasury account
dfx canister call token get_treasury_account '()' --network ic

# Check Indexer account
dfx canister call token get_indexer_account '()' --network ic

# Check any wallet balance
dfx canister call token icrc1_balance_of '(record { 
  owner = principal "PRINCIPAL_HERE"; 
  subaccount = null 
})' --network ic

# Check Treasury (Indexer) ICG balance — taxes accumulate here
dfx canister call token icrc1_balance_of '(record { 
  owner = principal "44rs7-5qaaa-aaaae-agyea-cai"; 
  subaccount = null 
})' --network ic

# Check total token supply
dfx canister call token icrc1_total_supply '()' --network ic
```

---
## **How it works behind the Scenes (Protocol Arch)**

```
ICG Token Canister (5r7wr-syaaa-aaaae-agydq-cai)
│
├──   Bot Blocker
│      └── Blocks any unknown canister from calling icrc1_transfer
│
├──   Tax System (5%)
│       ├── BUY  (Pool → User):  User receives 95%, Treasury gets 5%
│       └── SELL (User → Pool):  User pays 105% (100% to pool + 5% tax)
│
├──   Treasury Account → Indexer (44rs7-5qaaa-aaaae-agyea-cai)
│       └── All tax revenue flows here automatically
│
└──   DEX Registry (Exempt from Bot Blocker)
        ├── ICPSwap Pool (hb6n5-vyaaa-aaaar-qcaga-cai)
        ├── ICPSwap Router (3xwpq-ziaaa-aaaah-qcn4a-cai)
        ├── Indexer Canister (44rs7-5qaaa-aaaae-agyea-cai)
        └── ICP Ledger Canister (ryjl3-tyaaa-aaaaa-aaaba-cai)

Indexer Canister (44rs7-5qaaa-aaaae-agyea-cai)
├── Receives 5% tax from every swap
├── Distributes Rewards to Stakers
├── Pays Team Fees
└── Tax-exempt (won't be charged when redistributing)

Indexer Canister (44rs7-5qaaa-aaaae-agyea-cai)
├── 📥 Treasury: Receives 5% tax from every swap (Tax-exempt on transfer)
├── ⏱️ Balance Sync (Every 3 mins): Scans ledger to find top token holders
├── ⏱️ Auto-Swap (Every 3 mins): Automatically sells collected ICG tax for ICP on ICPSwap
├── ⏱️ Reward Distribution (Every 2 mins): Airdrops ICP to top holders & pays team
└── ⏱️ Cycle Management (Every 60s): Auto-tops up canisters with gas
```

---
## **💡 Good to Know**

1. **ICRC-1 Minting Account cannot hold balance** — always mint to a separate account.
2. **Bot Blocker blocks DEX canisters on first liquidity add** — must disable temporarily, register the pool, then re-enable.
3. **`dfx deploy` does an upgrade (not reinstall)** — stable variables are preserved.
4. **Pool creation fee (5 ICP) is one-time only** — the pool canister persists on-chain permanently.
5. **ICPSwap uses `icrc1_transfer` for Deposit step** — any canister restriction will block liquidity finalization.
