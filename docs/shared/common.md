# shared/common

## Type `Tokens`
``` motoko no-repl
type Tokens = Nat
```


## Type `Timestamp`
``` motoko no-repl
type Timestamp = Int
```


## Type `TxIndex`
``` motoko no-repl
type TxIndex = Nat
```


## Type `Account`
``` motoko no-repl
type Account = { owner : Principal; subaccount : ?Blob }
```


## Type `TransferArgs`
``` motoko no-repl
type TransferArgs = { from_subaccount : ?Blob; to : Account; amount : Tokens; fee : ?Tokens; memo : ?Blob; created_at_time : ?Nat64 }
```


## Type `TransferError`
``` motoko no-repl
type TransferError = {#BadFee : { expected_fee : Tokens }; #BadBurn : { min_burn_amount : Tokens }; #InsufficientFunds : { balance : Tokens }; #TooOld; #CreatedInFuture : { ledger_time : Nat64 }; #Duplicate : { duplicate_of : TxIndex }; #TemporarilyUnavailable; #GenericError : { error_code : Nat; message : Text }}
```


## Type `TransferResult`
``` motoko no-repl
type TransferResult = {#Ok : TxIndex; #Err : TransferError}
```


## Type `ApproveArgs`
``` motoko no-repl
type ApproveArgs = { from_subaccount : ?Blob; spender : Account; amount : Tokens; expected_allowance : ?Tokens; expires_at : ?Nat64; fee : ?Tokens; memo : ?Blob; created_at_time : ?Nat64 }
```


## Type `ApproveError`
``` motoko no-repl
type ApproveError = {#BadFee : { expected_fee : Tokens }; #InsufficientFunds : { balance : Tokens }; #AllowanceChanged : { current_allowance : Tokens }; #Expired : { ledger_time : Nat64 }; #TooOld; #CreatedInFuture : { ledger_time : Nat64 }; #Duplicate : { duplicate_of : TxIndex }; #TemporarilyUnavailable; #GenericError : { error_code : Nat; message : Text }}
```


## Type `ApproveResult`
``` motoko no-repl
type ApproveResult = {#Ok : TxIndex; #Err : ApproveError}
```


## Type `Allowance`
``` motoko no-repl
type Allowance = { allowance : Tokens; expires_at : ?Nat64 }
```


## Type `Metadata`
``` motoko no-repl
type Metadata = [(Text, Value)]
```


## Type `Value`
``` motoko no-repl
type Value = {#Nat : Nat; #Int : Int; #Text : Text; #Blob : Blob}
```


## Type `TokenConfig`
``` motoko no-repl
type TokenConfig = { name : Text; symbol : Text; decimals : Nat8; fee : Tokens; total_supply : Tokens; logo : ?Text }
```


## Type `TaxConfig`
``` motoko no-repl
type TaxConfig = { enabled : Bool; rate_bps : Nat16; treasury_share : Nat8; buyback_share : Nat8; exempt_accounts : [Account] }
```


## Type `BuybackConfig`
``` motoko no-repl
type BuybackConfig = { enabled : Bool; min_amount : Tokens; max_per_cycle : Tokens; interval_seconds : Nat64; trigger_threshold : Tokens }
```


## Type `TokenStats`
``` motoko no-repl
type TokenStats = { total_supply : Tokens; circulating_supply : Tokens; total_burned : Tokens; holders_count : Nat; transactions_count : Nat; tax_collected : Tokens; treasury_balance : Tokens; buyback_reserve : Tokens; last_buyback : ?Timestamp }
```


## Function `account_eq`
``` motoko no-repl
func account_eq(a1 : Account, a2 : Account) : Bool
```


## Function `account_hash`
``` motoko no-repl
func account_hash(account : Account) : Nat32
```


## Function `account_to_text`
``` motoko no-repl
func account_to_text(account : Account) : Text
```


## Function `now`
``` motoko no-repl
func now() : Timestamp
```


## Function `validate_memo`
``` motoko no-repl
func validate_memo(memo : ?Blob) : Bool
```


## Function `validate_amount`
``` motoko no-repl
func validate_amount(amount : Tokens) : Bool
```


## Value `MAX_MEMO_SIZE`
``` motoko no-repl
let MAX_MEMO_SIZE : Nat
```


## Value `NANOS_PER_SECOND`
``` motoko no-repl
let NANOS_PER_SECOND : Nat64
```


## Value `SECONDS_PER_DAY`
``` motoko no-repl
let SECONDS_PER_DAY : Nat64
```


## Value `BASIS_POINTS_SCALE`
``` motoko no-repl
let BASIS_POINTS_SCALE : Nat
```

