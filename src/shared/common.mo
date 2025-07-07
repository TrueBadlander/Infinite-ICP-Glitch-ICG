// shared/common.mo
// Common types and utilities for ICG ecosystem
// Shared across all canisters for consistency

import Principal "mo:base/Principal";
import Time "mo:base/Time";

module Common {

    // ================ BASIC TYPES ================

    public type Tokens = Nat;
    public type Timestamp = Int;
    public type TxIndex = Nat;

    // Account representation (ICRC standard)
    public type Account = {
        owner : Principal;
        subaccount : ?Blob;
    };

    // ================ ICRC STANDARD TYPES ================

    public type TransferArgs = {
        from_subaccount : ?Blob;
        to : Account;
        amount : Tokens;
        fee : ?Tokens;
        memo : ?Blob;
        created_at_time : ?Nat64;
    };

    public type TransferError = {
        #BadFee : { expected_fee : Tokens };
        #BadBurn : { min_burn_amount : Tokens };
        #InsufficientFunds : { balance : Tokens };
        #TooOld;
        #CreatedInFuture : { ledger_time : Nat64 };
        #Duplicate : { duplicate_of : TxIndex };
        #TemporarilyUnavailable;
        #GenericError : { error_code : Nat; message : Text };
    };

    public type TransferResult = {
        #Ok : TxIndex;
        #Err : TransferError;
    };

    public type ApproveArgs = {
        from_subaccount : ?Blob;
        spender : Account;
        amount : Tokens;
        expected_allowance : ?Tokens;
        expires_at : ?Nat64;
        fee : ?Tokens;
        memo : ?Blob;
        created_at_time : ?Nat64;
    };

    public type ApproveError = {
        #BadFee : { expected_fee : Tokens };
        #InsufficientFunds : { balance : Tokens };
        #AllowanceChanged : { current_allowance : Tokens };
        #Expired : { ledger_time : Nat64 };
        #TooOld;
        #CreatedInFuture : { ledger_time : Nat64 };
        #Duplicate : { duplicate_of : TxIndex };
        #TemporarilyUnavailable;
        #GenericError : { error_code : Nat; message : Text };
    };

    public type ApproveResult = {
        #Ok : TxIndex;
        #Err : ApproveError;
    };

    public type Allowance = {
        allowance : Tokens;
        expires_at : ?Nat64;
    };

    public type Metadata = [(Text, Value)];

    public type Value = {
        #Nat : Nat;
        #Int : Int;
        #Text : Text;
        #Blob : Blob;
    };

    // ================ ICG SPECIFIC TYPES ================

    public type TokenConfig = {
        name : Text;
        symbol : Text;
        decimals : Nat8;
        fee : Tokens;
        total_supply : Tokens;
        logo : ?Text;
    };

    public type TaxConfig = {
        enabled : Bool;
        rate_bps : Nat16; // basis points (100 = 1%)
        treasury_share : Nat8; // percentage (60 = 60%)
        buyback_share : Nat8; // percentage (40 = 40%)
        exempt_accounts : [Account];
    };

    public type BuybackConfig = {
        enabled : Bool;
        min_amount : Tokens;
        max_per_cycle : Tokens;
        interval_seconds : Nat64;
        trigger_threshold : Tokens;
    };

    public type TokenStats = {
        total_supply : Tokens;
        circulating_supply : Tokens;
        total_burned : Tokens;
        holders_count : Nat;
        transactions_count : Nat;
        tax_collected : Tokens;
        treasury_balance : Tokens;
        buyback_reserve : Tokens;
        last_buyback : ?Timestamp;
    };

    // ================ UTILITY FUNCTIONS ================

    public func account_eq(a1 : Account, a2 : Account) : Bool {
        Principal.equal(a1.owner, a2.owner) and a1.subaccount == a2.subaccount
    };

    public func account_hash(account : Account) : Nat32 {
        Principal.hash(account.owner);
    };

    public func account_to_text(account : Account) : Text {
        let owner_text = Principal.toText(account.owner);
        switch (account.subaccount) {
            case (?subaccount) owner_text # ":" # debug_show (subaccount);
            case null owner_text;
        };
    };

    public func now() : Timestamp {
        Time.now();
    };

    public func validate_memo(memo : ?Blob) : Bool {
        switch (memo) {
            case (?m) m.size() <= 32;
            case null true;
        };
    };

    public func validate_amount(amount : Tokens) : Bool {
        amount > 0;
    };

    // ================ CONSTANTS ================

    public let MAX_MEMO_SIZE : Nat = 32;
    public let NANOS_PER_SECOND : Nat64 = 1_000_000_000;
    public let SECONDS_PER_DAY : Nat64 = 86_400;
    public let BASIS_POINTS_SCALE : Nat = 10_000; // 100% = 10,000 basis points

};
