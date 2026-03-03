# ICG Token Swap Failure Analysis: Why Users Lose tICP (ICRC1 Workflow)

## The Critical Issue

**Symptom:** When the swap pool canister is removed from the ICG token's registered DEXes, users attempting to swap tICP → ICG experience:
- ✅ Deposit shows "successful" 
- ✅ Swap shows "successful"
- ❌ Withdraw FAILS
- ❌ User's funds STUCK in pool
- 💸 **User funds are trapped in pool's internal balance**

---

## Root Cause Analysis

### How ICPSwap ICRC1 Workflow Works (What You're Actually Using)

Since ICG token is ICRC1 (not ICRC2), ICPSwap uses **Workflow 1**:

```
1. User calls tICP.icrc1_transfer()
   ├─ Transfers tICP to pool's subaccount
   ├─ Caller = USER (not canister)
   ✅ Success - user's tICP sent to pool subaccount

2. User calls pool.deposit({ token: tICP, amount: X })
   ├─ Pool credits tICP to user's internal balance
   ✅ Success - tICP now in pool's internal accounting
   
3. User calls pool.swap({ amountIn: X, zeroForOne: false })
   ├─ Pool executes swap internally
   ├─ Calculates output amount
   ├─ Credits ICG to user's internal balance in pool
   ✅ Success - swap executed, ICG credited internally
   
4. User calls pool.withdraw({ token: ICG, amount: Y })
   ├─ Pool tries to call ICG.icrc1_transfer({ to: user, amount: Y })
   ├─ Caller = POOL CANISTER
   ├─ ICG token checks: is caller a registered DEX?
   ❌ TRAP: "Canister transfers not permitted - caller must be a registered DEX"
   
5. Withdraw FAILS
   ❌ User's tICP: GONE (already deposited and swapped)
   ❌ User's ICG: STUCK in pool's internal balance
   ❌ Cannot withdraw because pool is blocked!
```

---

## The Fatal Flaw: Withdraw Blocked After Successful Swap

### Why This Happens

**ICPSwap pools operate across FOUR separate steps:**

1. **Transfer** - User sends tokens to pool subaccount (ICRC1 transfer)
2. **Deposit** - Pool credits tokens to internal balance
3. **Swap** - Pool executes swap, credits output tokens internally
4. **Withdraw** - Pool sends output tokens to user

**The problem:** Pool cannot withdraw ICG if it's not registered!

```
┌─────────────────────────────────────────────────────────┐
│ ICRC1 Workflow (4 separate user calls)                  │
│                                                          │
│  Step 1: User → tICP ledger                             │
│  ┌──────────────────────────────────────────────┐      │
│  │ icrc1_transfer(user → pool subaccount)       │      │
│  │ Caller = USER (not canister)                 │      │
│  │ ✅ SUCCESS - Bot blocking doesn't apply!     │      │
│  └──────────────────────────────────────────────┘      │
│                                                          │
│  Step 2: User → pool.deposit()                          │
│  ┌──────────────────────────────────────────────┐      │
│  │ Pool credits tICP to user's internal balance │      │
│  │ ✅ SUCCESS                                    │      │
│  └──────────────────────────────────────────────┘      │
│                                                          │
│  Step 3: User → pool.swap()                             │
│  ┌──────────────────────────────────────────────┐      │
│  │ Pool executes swap internally                │      │
│  │ Pool credits ICG to user's internal balance  │      │
│  │ ✅ SUCCESS                                    │      │
│  └──────────────────────────────────────────────┘      │
│                                                          │
│  Step 4: User → pool.withdraw()                         │
│  ┌──────────────────────────────────────────────┐      │
│  │ Pool → ICG.icrc1_transfer(pool → user)      │      │
│  │ Caller = POOL CANISTER                       │      │
│  │ ❌ TRAP: Not a registered DEX                │      │
│  └──────────────────────── 

**All three user-initiated steps succeed!**

```bash
# Step 1: Transfer succeeds
icrc1_transfer({ to: pool_subaccount, amount: X })
> Ok(12345)  # ✅ Success!

# Step 2: Deposit succeeds  
pool.deposit({ token: tICP, amount: X })
> Ok(12345)  # ✅ Success!

# Step 3: Swap succeeds
pool.swap({ amountIn: X, zeroForOne: false })
> Ok(54321)  # ✅ Success! (ICG amount credited internally)

# Step 4: Withdraw FAILS
pool.withdraw({ token: ICG, amount: Y })
> ❌ TRAP or Error: "Canister transfers not permitted"
```

From the user's perspective:
- They successfully deposited tICP ✅
- They successfully executed the swap ✅
- Pool shows they have ICG in their balance ✅
- But they **CANNOT withdraw** the ICG ❌
- Their funds are **TRAPPED** in the pool's internal accountingtely:

```bash
# This always  in each step:**

**Step 1-3 (Deposit & Swap):**
- Caller = USER (regular principal, not canister)
- `is_canister_principal(caller)` = FALSE
- Bot blocking doesn't trigger ✅
- User successfully deposits and swaps ✅

**Step 4 (Withdraw):**
1. Pool (caller) tries to send ICG to user via `icrc1_transfer`
2. `is_canister_pUses ICRC1 Workflow (Not ICRC2)

Looking at the codebase:

```bash
$ grep -r "icrc2_transfer_from" src/backend/src/Token.mo
# No matches!
```

**ICG Token has NO `icrc2_transfer_from` function!**

This means:
- Pool MUST use ICRC1 Workflow (4 steps: transfer → deposit → swap → withdraw)
- Pool CANNOT use ICRC2 Workflow (depositFromAndSwap - requires `transfer_from`)
- When withdrawing, pool becomes the `caller` of `icrc1_transfer`
- Bot protection blocks the pool if not registered

---

## The Critical Difference Between Workflows

### ICRC1 Workflow (What you're using):

```
Step 1: User → tICP.icrc1_transfer(to: pool_subaccount) ✅
        Caller = USER → Bot blocking doesn't apply

Step 2: User → pool.deposit() ✅
        Internal pool accounting

Step 3: User → pool.swap() ✅
        Internal pool accounting

Step 4: User → pool.withdraw()
        Pool → ICG.icrc1_transfer(to: user) ❌
        Caller = POOL → Bot blocking TRIGGERS!
```

### Why Steps 1-3 Succeed But Step 4 Fails:

- **Steps 1-3**: User is the caller, so no canister restrictions
- **Step 4**: Pool is the caller, blocked if not registered
- **Result**: Funds trapped in pool's internal balance

**ICG Token has NO `icrc2_transfer_from` function!**
Failure Mode in ICRC1 Workflow

### When Pool IS Registered:
```
Step 1-3: User deposits, swaps ✅
Step 4: Pool → ICG.icrc1_transfer(to: user) ✅ (Pool is registered)
Result: User successfully gets ICG ✅
```

### When Pool NOT Registered:
```
Step 1: User → tICP.icrc1_transfer ✅ (User is caller, not blocked)
Step 2: User → pool.deposit() ✅ (Internal accounting)
Step 3: User → pool.swap() ✅ (Internal accounting, ICG credited)
Step 4: Pool → ICG.icrc1_transfer ❌ (Pool is caller, BLOCKED!)
                                        
Result: 
- tICP: Deposited and swapped (in pool)
- ICG: Credited to user's balance in pool
- Withdraw: BLOCKED - cannot extract ICG
- User funds: TRAPPED in pool's internal accounting
User → tICP Ledger: icrc2_approve ✅deposits/swaps.

### 2. **Multi-Step Process**
Deposit and swap succeed, but withdraw fails - funds trapped mid-process.

### 3. **Silent Partial Failure**
Deposit and swap show success, only withdraw reveals the problem.

### 4. **Funds Stuck in Pool's Internal Accounting**
The pool has credited the user's ICG internally, but cannot transfer it out.

### 5. **User Sees "Success" Until Withdraw**
Steps 1-3 all succeed, masking the failure that comes in step 4.

### 6. **Cannot Query Internal Balance Easily**
User can call `getUserUnusedBalance(principal)` on pool to see their stuck ICG, but cannot withdraw it
That's why the indexer uses a 4-step manual process for ICG → tICP:
1. Transfer ICG to pool subaccount
2. Call deposit()
3. Call swap()
4. Call withdraw()

---

## The Three-Way Failure Mode

### When Pool IS Registered:
```
tICP ledger ← pool (pull via ICRC-2) ✅
ICG token  → user (push via ICRC-1)  ✅
```REQUIRED - Current Practice)
✅ Simple
✅ Immediate
✅ Prevents the issue entirely
❌ Manual management required

**This is the ONLY viable solution for ICRC1 workflow.**

### Option 2: Change icrc1_transfer to Return Error Instead of Trap
```motoko
public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    if (bot_blocking_enabled and is_canister_principal(caller) and not is_registered_dex(caller)) {
        return #Err(#GenericError({ 
            error_code = 403; 
            message = "Canister transfers not permitted" 
        }));
    };
    // ...
}
```

**Benefits:**
- Pool's withdraw would fail gracefully with an error
- No trap = cleaner error handling
- User can see the specific error

**Limitation:**
- Funds STILL stuck in pool's internal balance
- User would need to contact ICPSwap team
- Doesn't prevent the issue, just makes it clearer

### Option 3: Pool-Side Validation (Not in your control)
Ideally, ICPSwap pool would:
1. Check if it's registered with output token before accepting swaps
2. Return clear error: "Cannot withdraw ICG - pool not registered"
3. Allow admin recovery of stuck funds

**But this is ICPSwap's code, not yours.**

### ⚠️ Why ICRC-2 Won't Help Here

Adding ICRC-2 would help with deposits (Workflow 2), but:
- Users are already using Workflow 1 (ICRC1)
- Withdraw ALWAYS uses `icrc1_transfer` (pool → user)
- Problem occurs in withdraw, not deposit
- **Pool must be registered regardless of workflow**
    
    // Now pool can pull ICG from users
    // If this fails, nothing has been committed yet
}
```

**Benefits:**
- Pool can pull ICG instead of pushing
- Bot check happens BEFORE any transfers
- Symmetric behavior with tICP
- Failure detected before user loses funds

### Option 3: Change icrc1_transfer to Return Error Instead of Trap
```motoko
public shared ({ caller }) func icrc1_transfer(args : ICRC1.TransferArgs) : async ICRC1.TransferResult {
    if (bot_blocking_enabled and is_canister_principal(caller) and not is_registered_dex(caller)) {
        return #Err(#GenericError({ 
            error_code = 403; 
            message = "Canister transfers not permitted" 
        }));
    };Deposit (Steps 1-2) | Swap (Step 3) | Withdraw (Step 4) | Final Result |
|----------|------------------|---------------------|---------------|-------------------|--------------|
| **Normal** | ✅ Yes | ✅ Success | ✅ Success | ✅ Success | ✅ User gets ICG |
| **Your Issue** | ❌ No | ✅ Success | ✅ Success | ❌ **BLOCKED** | ❌ **ICG STUCK** |
| **Error Return** | ❌ No | ✅ Success | ✅ Success | ❌ Error (not trap) | ❌ ICG stuck (clearer error) |

---

## Critical Understanding

### The 4-Step ICRC1 Workflow:

```
┌──────────────┬─────────────────┬──────────────┬─────────────────┐
│ Step         │ Caller          │ Bot Check?   │ Result          │
├──────────────┼─────────────────┼──────────────┼─────────────────┤
│ 1. Transfer  │ USER            │ ❌ No block  │ ✅ Success      │
│ 2. Deposit   │ USER → Pool     │ N/A          │ ✅ Success      │
│ 3. Swap      │ USER → Pool     │ N/A          │ ✅ Success      │
│ 4. Withdraw  │ POOL → ICG      │ ✅ BLOCKED!  │ ❌ TRAP/FAIL    │
└──────────────┴─────────────────┴──────────────┴─────────────────┘
```

**Key Insight:** The pool is only the `caller` in step 4 (withdraw), not in steps 1-3!

---

## Recommendation

**CRITICAL:** Keep `exkve-2iaaa-aaaar-qb3va-cai` and ALL pool canisters registered at all times.

**Why this is non-negotiable:**
1. Deposit and swap will succeed even if pool not registered
2. Users will think swap is complete
3. Withdraw will fail silently
4. Funds will be trapped in pool's internal accounting
5. **No way to recover without ICPSwap team intervention**

**Long-term:** Change `D.trap()` to return an error in `icrc1_transfer` so:
1. Withdraw fails with clear error message
2. No canister trap
3. User knows exactly what went wrong
4. Still requires pool registration, but clearer failure mode

The fundamental issue is that **ICRC1 workflow requires pool to push tokens in withdraw**, and ICG's bot protection using `trap()` blocks this if pool isn't registered. The trap happens AFTER the user has already deposited and swapped their tokens
| **Current** | ✅ Yes | ❌ No | ✅ Works (pool pushes ICG) |
| **Your Issue** | ❌ No | ❌ No | ❌ User loses tICP |
| **With ICRC-2** | ❌ No | ✅ Yes | ✅ Fails early, no loss |
| **With ICRC-2** | ✅ Yes | ✅ Yes | ✅ Works perfectly |

---

## Recommendation

**Immediate:** Keep `exkve-2iaaa-aaaar-qb3va-cai` registered at all times.

**Long-term:** Implement ICRC-2 on ICG token with proper error handling so:
1. Bot protection happens before any funds move
2. Failures are detected early
3. No partial state commits
4. Users never lose funds

The fundamental issue is that **multi-canister operations are non-atomic**, and ICG's bot protection using `trap()` happens too late in the process after the user's tICP has already been transferred.
