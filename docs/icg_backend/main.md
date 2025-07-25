# icg_backend/main

## Actor Class `ICGToken`

``` motoko no-repl
class ICGToken(init : { initial_mints : [{ account : { owner : Principal; subaccount : ?Blob }; amount : Nat }]; minting_account : { owner : Principal; subaccount : ?Blob }; token_name : Text; token_symbol : Text; decimals : Nat8; total_supply : Nat; transfer_fee : Nat; tax_rate : Nat; sell_icg_for_icp_frequency : Nat; distribution_frequency : Nat; dex_canister_id : Principal; icp_canister_id : Principal })
```

1) Only one mint: 100% into your deployer - initial_mints
2) One-time minter, blackholed in `init()` - minting_account
3) Standard metadata - token_name, token_symbol, decimals, total_supply
4) Any per‐transfer fee (you can leave this 0 if you want) - transfer_fee
5) Your swap tax rate (5%) - tax_rate
6) Sell ICG for ICP frequency (in minutes) - sell_icg_for_icp_frequency
7) Distribution frequency (in minutes) - distribution_frequency
8) DEX canister ID - dex_canister_id
9) ICP ledger canister ID - icp_canister_id

### Type `Account`
``` motoko no-repl
type Account = { owner : Principal; subaccount : ?Subaccount }
```



### Type `Subaccount`
``` motoko no-repl
type Subaccount = Blob
```



### Type `Tokens`
``` motoko no-repl
type Tokens = Nat
```



### Type `Memo`
``` motoko no-repl
type Memo = Blob
```



### Type `Timestamp`
``` motoko no-repl
type Timestamp = Nat64
```



### Type `Duration`
``` motoko no-repl
type Duration = Nat64
```



### Type `TxIndex`
``` motoko no-repl
type TxIndex = Nat
```



### Type `TxLog`
``` motoko no-repl
type TxLog = Buffer.Buffer<Transaction>
```



### Type `Value`
``` motoko no-repl
type Value = {#Nat : Nat; #Int : Int; #Blob : Blob; #Text : Text}
```



### Type `Operation`
``` motoko no-repl
type Operation = {#Approve : Approve; #Transfer : Transfer; #Burn : Transfer; #Mint : Transfer; #Tax : Tax}
```



### Type `CommonFields`
``` motoko no-repl
type CommonFields = { memo : ?Memo; fee : ?Tokens; created_at_time : ?Timestamp }
```



### Type `Approve`
``` motoko no-repl
type Approve = CommonFields and { from : Account; spender : Account; amount : Nat; expires_at : ?Nat64 }
```



### Type `TransferSource`
``` motoko no-repl
type TransferSource = {#Init; #Icrc1Transfer; #Icrc2TransferFrom; #DexTrade}
```



### Type `Transfer`
``` motoko no-repl
type Transfer = CommonFields and { spender : Account; source : TransferSource; to : Account; from : Account; amount : Tokens }
```



### Type `Tax`
``` motoko no-repl
type Tax = CommonFields and { from : Account; to : Account; amount : Tokens; trade_type : {#Buy; #Sell}; token_type : {#ICG}; swap_timing : {#PreSwap; #PostSwap} }
```



### Type `Allowance`
``` motoko no-repl
type Allowance = { allowance : Nat; expires_at : ?Nat64 }
```



### Type `Transaction`
``` motoko no-repl
type Transaction = { operation : Operation; fee : Tokens; timestamp : Timestamp }
```



### Type `DeduplicationError`
``` motoko no-repl
type DeduplicationError = {#TooOld; #Duplicate : { duplicate_of : TxIndex }; #CreatedInFuture : { ledger_time : Timestamp }}
```



### Type `CommonError`
``` motoko no-repl
type CommonError = {#InsufficientFunds : { balance : Tokens }; #BadFee : { expected_fee : Tokens }; #TemporarilyUnavailable; #GenericError : { error_code : Nat; message : Text }}
```



### Type `TransferError`
``` motoko no-repl
type TransferError = DeduplicationError or CommonError or {#BadBurn : { min_burn_amount : Tokens }}
```



### Type `ApproveError`
``` motoko no-repl
type ApproveError = DeduplicationError or CommonError or {#Expired : { ledger_time : Nat64 }; #AllowanceChanged : { current_allowance : Nat }}
```



### Type `TransferFromError`
``` motoko no-repl
type TransferFromError = TransferError or {#InsufficientAllowance : { allowance : Nat }}
```



### Type `Result`
``` motoko no-repl
type Result<T, E> = {#Ok : T; #Err : E}
```



### Type `Dex`
``` motoko no-repl
type Dex = actor { getQuote : shared query (path : [Principal], amountIn : Nat) -> async Result<[Nat], Text>; swapExactTokensForTokens : shared (path : [Principal], amountIn : Nat, minAmountOut : Nat, recipient : Account, deadline : ?Timestamp) -> async Result<[Nat], Text> }
```



### Type `ICPLedger`
``` motoko no-repl
type ICPLedger = actor { icrc1_balance_of : shared query (account : Account) -> async Nat; icrc1_transfer : shared (args : { from_subaccount : ?Subaccount; to : Account; amount : Nat; fee : ?Nat; memo : ?Memo; created_at_time : ?Timestamp }) -> async Result<Nat, Text> }
```



### Function `distributeICP`
``` motoko no-repl
func distributeICP() : async Result<Text, Text>
```



### Function `claimICP`
``` motoko no-repl
func claimICP() : async Result<Nat, Text>
```



### Function `getClaimableICP`
``` motoko no-repl
func getClaimableICP(user : Principal) : async Nat
```



### Function `addDex`
``` motoko no-repl
func addDex(dexPrincipal : Principal) : async Result<(), Text>
```



### Function `removeDex`
``` motoko no-repl
func removeDex(dexPrincipal : Principal) : async Result<(), Text>
```



### Function `isDex`
``` motoko no-repl
func isDex(principal : Principal) : async Bool
```



### Function `getTaxRate`
``` motoko no-repl
func getTaxRate() : async Nat
```



### Function `getTreasury`
``` motoko no-repl
func getTreasury() : async Account
```



### Function `icrc1_transfer`
``` motoko no-repl
func icrc1_transfer() : async Result<TxIndex, TransferError>
```



### Function `icrc1_balance_of`
``` motoko no-repl
func icrc1_balance_of(account : Account) : async Tokens
```



### Function `icrc1_total_supply`
``` motoko no-repl
func icrc1_total_supply() : async Tokens
```



### Function `icrc1_minting_account`
``` motoko no-repl
func icrc1_minting_account() : async ?Account
```



### Function `icrc1_name`
``` motoko no-repl
func icrc1_name() : async Text
```



### Function `icrc1_symbol`
``` motoko no-repl
func icrc1_symbol() : async Text
```



### Function `icrc1_decimals`
``` motoko no-repl
func icrc1_decimals() : async Nat8
```



### Function `icrc1_fee`
``` motoko no-repl
func icrc1_fee() : async Nat
```



### Function `icrc1_metadata`
``` motoko no-repl
func icrc1_metadata() : async [(Text, Value)]
```



### Function `icrc1_supported_standards`
``` motoko no-repl
func icrc1_supported_standards() : async [{ name : Text; url : Text }]
```



### Function `icrc2_approve`
``` motoko no-repl
func icrc2_approve() : async Result<TxIndex, ApproveError>
```



### Function `icrc2_transfer_from`
``` motoko no-repl
func icrc2_transfer_from() : async Result<TxIndex, TransferFromError>
```



### Function `icrc2_allowance`
``` motoko no-repl
func icrc2_allowance() : async Allowance
```



### Function `icrc_oldest_transaction_id`
``` motoko no-repl
func icrc_oldest_transaction_id() : async ?Nat
```



### Function `icrc_greatest_transaction_id`
``` motoko no-repl
func icrc_greatest_transaction_id() : async ?Nat
```



### Function `icrc_transaction_by_index`
``` motoko no-repl
func icrc_transaction_by_index(index : Nat) : async ?Transaction
```



### Function `icrc_get_transactions`
``` motoko no-repl
func icrc_get_transactions(GetTransactionsArgs : { start : Nat; length : Nat }) : async { transactions : [Transaction] }
```



### Type `DexIntegration`
``` motoko no-repl
type DexIntegration = { dex_principal : Principal; integration_type : {#KongSwap}; tax_collection_mode : {#ICGOnly} }
```



### Function `registerDexIntegration`
``` motoko no-repl
func registerDexIntegration(integration : DexIntegration) : async Result<(), Text>
```



### Function `setPaused`
``` motoko no-repl
func setPaused(paused : Bool) : async Result<(), Text>
```



### Function `getPaused`
``` motoko no-repl
func getPaused() : async Bool
```



### Function `notifySwap`
``` motoko no-repl
func notifySwap(swapper : Account, amount : Tokens, direction : {#Buy; #Sell}, pool : Principal, details : ?Text) : async Result<TxIndex, Text>
```



### Function `setMintingAccount`
``` motoko no-repl
func setMintingAccount(newMintingAccount : Account) : async Result<(), Text>
```



### Function `getMintingAccount`
``` motoko no-repl
func getMintingAccount() : async Account
```



### Function `tick`
``` motoko no-repl
func tick() : async ()
```



### Function `startTimer`
``` motoko no-repl
func startTimer() : async ()
```

