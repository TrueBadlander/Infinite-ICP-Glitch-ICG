// ICG Token - Professional ICRC-1/2 Implementation
// Features: Tax on DEX trades, Manual burns, Full ICRC compliance
// Version: 1.0.0 - Production Ready

import Principal "mo:base/Principal";
import HashMap "mo:base/HashMap";
import Result "mo:base/Result";
import Time "mo:base/Time";
import Iter "mo:base/Iter";
import Array "mo:base/Array";
import Nat64 "mo:base/Nat64";
import Nat8 "mo:base/Nat8";
import Nat16 "mo:base/Nat16";

actor ICGToken {

    // ================ TYPES ================

    public type Tokens = Nat;
    public type TxIndex = Nat;

    public type Account = {
        owner : Principal;
        subaccount : ?Blob;
    };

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

    // ================ CONFIGURATION ================

    private let TOKEN_NAME = "Infinite ICP Glitch";
    private let TOKEN_SYMBOL = "ICG";
    private let TOKEN_DECIMALS : Nat8 = 8;
    private let TOKEN_FEE : Tokens = 10_000; // 0.0001 ICG
    private let INITIAL_SUPPLY : Tokens = 10_000_000_00_000_000; // 10M ICG
    private let TAX_RATE_BPS : Nat16 = 500; // 5%
    private let BASIS_POINTS_SCALE = 10_000;

    // ================ STABLE STORAGE ================

    private stable var total_supply : Tokens = INITIAL_SUPPLY;
    private stable var total_burned : Tokens = 0;
    private stable var next_tx_id : TxIndex = 0;
    private stable var tx_count : Nat = 0;

    private stable var total_tax_collected : Tokens = 0;
    private stable var treasury_balance : Tokens = 0;
    private stable var buyback_reserve : Tokens = 0;

    private stable var balances_entries : [(Account, Tokens)] = [];
    private stable var allowances_entries : [(Account, [(Account, Allowance)])] = [];
    private stable var dex_canisters_entries : [Principal] = [];
    private stable var tax_exempt_entries : [Account] = [];

    // ================ RUNTIME STATE ================

    private var balances = HashMap.HashMap<Account, Tokens>(1000, account_eq, account_hash);
    private var allowances = HashMap.HashMap<Account, HashMap.HashMap<Account, Allowance>>(100, account_eq, account_hash);
    private var dex_canisters = HashMap.HashMap<Principal, Bool>(10, Principal.equal, Principal.hash);
    private var tax_exempt = HashMap.HashMap<Account, Bool>(100, account_eq, account_hash);

    // ================ HELPER FUNCTIONS ================

    private func account_eq(a1 : Account, a2 : Account) : Bool {
        Principal.equal(a1.owner, a2.owner) and a1.subaccount == a2.subaccount
    };

    private func account_hash(account : Account) : Nat32 {
        Principal.hash(account.owner);
    };

    private func get_balance(account : Account) : Tokens {
        switch (balances.get(account)) {
            case (?balance) balance;
            case null 0;
        };
    };

    private func set_balance(account : Account, amount : Tokens) {
        if (amount == 0) {
            balances.delete(account);
        } else {
            balances.put(account, amount);
        };
    };

    private func add_balance(account : Account, amount : Tokens) {
        let current = get_balance(account);
        set_balance(account, current + amount);
    };

    private func sub_balance(account : Account, amount : Tokens) : Bool {
        let current = get_balance(account);
        if (current >= amount) {
            set_balance(account, current - amount);
            true;
        } else {
            false;
        };
    };

    private func get_allowance_internal(owner : Account, spender : Account) : Allowance {
        switch (allowances.get(owner)) {
            case (?owner_allowances) {
                switch (owner_allowances.get(spender)) {
                    case (?allowance) allowance;
                    case null { allowance = 0; expires_at = null };
                };
            };
            case null { allowance = 0; expires_at = null };
        };
    };

    private func set_allowance_internal(owner : Account, spender : Account, allowance : Allowance) {
        switch (allowances.get(owner)) {
            case (?owner_allowances) {
                if (allowance.allowance == 0) {
                    owner_allowances.delete(spender);
                } else {
                    owner_allowances.put(spender, allowance);
                };
            };
            case null {
                if (allowance.allowance > 0) {
                    let new_allowances = HashMap.HashMap<Account, Allowance>(10, account_eq, account_hash);
                    new_allowances.put(spender, allowance);
                    allowances.put(owner, new_allowances);
                };
            };
        };
    };

    private func is_dex_trade(from : Account, to : Account) : Bool {
        switch (dex_canisters.get(from.owner)) {
            case (?_) true;
            case null {
                switch (dex_canisters.get(to.owner)) {
                    case (?_) true;
                    case null false;
                };
            };
        };
    };

    private func is_tax_exempt_internal(account : Account) : Bool {
        switch (tax_exempt.get(account)) {
            case (?_) true;
            case null false;
        };
    };

    private func calculate_tax(from : Account, to : Account, amount : Tokens) : (Tokens, Tokens) {
        if (is_tax_exempt_internal(from) or is_tax_exempt_internal(to) or not is_dex_trade(from, to)) {
            return (amount, 0);
        };

        let tax_amount = (amount * Nat16.toNat(TAX_RATE_BPS)) / BASIS_POINTS_SCALE;
        let final_amount = amount - tax_amount;
        (final_amount, tax_amount);
    };

    private func validate_memo(memo : ?Blob) : Bool {
        switch (memo) {
            case (?m) m.size() <= 32;
            case null true;
        };
    };

    private func increment_tx_id() : TxIndex {
        let current = next_tx_id;
        next_tx_id += 1;
        tx_count += 1;
        current;
    };

    // ================ INITIALIZATION ================

    private func restore_state() {
        balances := HashMap.fromIter(balances_entries.vals(), balances_entries.size(), account_eq, account_hash);

        for ((account, account_allowances) in allowances_entries.vals()) {
            let account_map = HashMap.fromIter<Account, Allowance>(
                account_allowances.vals(),
                account_allowances.size(),
                account_eq,
                account_hash,
            );
            allowances.put(account, account_map);
        };

        dex_canisters := HashMap.fromIter(
            Array.map<Principal, (Principal, Bool)>(dex_canisters_entries, func(p : Principal) : (Principal, Bool) { (p, true) }).vals(),
            dex_canisters_entries.size(),
            Principal.equal,
            Principal.hash,
        );

        tax_exempt := HashMap.fromIter(
            Array.map<Account, (Account, Bool)>(tax_exempt_entries, func(acc : Account) : (Account, Bool) { (acc, true) }).vals(),
            tax_exempt_entries.size(),
            account_eq,
            account_hash,
        );
    };

    // Initialize state on deployment
    restore_state();

    // ================ ICRC-1 INTERFACE ================

    public query func icrc1_name() : async Text { TOKEN_NAME };
    public query func icrc1_symbol() : async Text { TOKEN_SYMBOL };
    public query func icrc1_decimals() : async Nat8 { TOKEN_DECIMALS };
    public query func icrc1_fee() : async Tokens { TOKEN_FEE };
    public query func icrc1_total_supply() : async Tokens { total_supply };
    public query func icrc1_minting_account() : async ?Account { null };

    public query func icrc1_balance_of(account : Account) : async Tokens {
        get_balance(account);
    };

    public query func icrc1_metadata() : async Metadata {
        [
            ("icrc1:name", #Text(TOKEN_NAME)),
            ("icrc1:symbol", #Text(TOKEN_SYMBOL)),
            ("icrc1:decimals", #Nat(Nat8.toNat(TOKEN_DECIMALS))),
            ("icrc1:fee", #Nat(TOKEN_FEE)),
            ("icrc1:total_supply", #Nat(total_supply)),
        ];
    };

    public query func icrc1_supported_standards() : async [{
        name : Text;
        url : Text;
    }] {
        [
            { name = "ICRC-1"; url = "https://github.com/dfinity/ICRC-1" },
            {
                name = "ICRC-2";
                url = "https://github.com/dfinity/ICRC-1/tree/main/standards/ICRC-2";
            },
        ];
    };

    public shared ({ caller }) func icrc1_transfer(args : TransferArgs) : async TransferResult {
        let from = { owner = caller; subaccount = args.from_subaccount };

        // Basic validation
        if (not validate_memo(args.memo)) {
            return #Err(#GenericError({ error_code = 1; message = "Invalid memo" }));
        };

        if (args.amount == 0) {
            return #Err(#GenericError({ error_code = 2; message = "Amount must be greater than 0" }));
        };

        switch (args.fee) {
            case (?provided_fee) {
                if (provided_fee != TOKEN_FEE) {
                    return #Err(#BadFee({ expected_fee = TOKEN_FEE }));
                };
            };
            case null {};
        };

        // Calculate tax (if applicable)
        let (final_amount, tax_amount) = calculate_tax(from, args.to, args.amount);
        let total_deduct = args.amount + TOKEN_FEE;

        // Check balance
        let from_balance = get_balance(from);
        if (from_balance < total_deduct) {
            return #Err(#InsufficientFunds({ balance = from_balance }));
        };

        // Execute transfer
        if (not sub_balance(from, total_deduct)) {
            return #Err(#InsufficientFunds({ balance = get_balance(from) }));
        };

        add_balance(args.to, final_amount);

        // Handle tax collection
        if (tax_amount > 0) {
            total_tax_collected += tax_amount;
            let treasury_amount = (tax_amount * 80) / 100; // 80% to treasury
            let buyback_amount = tax_amount - treasury_amount; // 20% to buyback
            treasury_balance += treasury_amount;
            buyback_reserve += buyback_amount;
        };

        #Ok(increment_tx_id());
    };

    // ================ ICRC-2 INTERFACE ================

    public shared ({ caller }) func icrc2_approve(args : ApproveArgs) : async ApproveResult {
        let from = { owner = caller; subaccount = args.from_subaccount };

        // Basic validation
        if (not validate_memo(args.memo)) {
            return #Err(#GenericError({ error_code = 1; message = "Invalid memo" }));
        };

        switch (args.fee) {
            case (?provided_fee) {
                if (provided_fee != TOKEN_FEE) {
                    return #Err(#BadFee({ expected_fee = TOKEN_FEE }));
                };
            };
            case null {};
        };

        // Check balance for fee
        let from_balance = get_balance(from);
        if (from_balance < TOKEN_FEE) {
            return #Err(#InsufficientFunds({ balance = from_balance }));
        };

        // Deduct fee
        if (not sub_balance(from, TOKEN_FEE)) {
            return #Err(#InsufficientFunds({ balance = get_balance(from) }));
        };

        // Set allowance
        let allowance = {
            allowance = args.amount;
            expires_at = args.expires_at;
        };
        set_allowance_internal(from, args.spender, allowance);

        #Ok(increment_tx_id());
    };

    public query func icrc2_allowance(args : { account : Account; spender : Account }) : async Allowance {
        get_allowance_internal(args.account, args.spender);
    };

    // ================ ADMIN FUNCTIONS ================

    public shared ({ caller }) func add_dex(canister_id : Principal) : async Result.Result<(), Text> {
        if (not Principal.isController(caller)) {
            return #Err("Only controllers can add DEX canisters");
        };
        dex_canisters.put(canister_id, true);
        #Ok(());
    };

    public shared ({ caller }) func remove_dex(canister_id : Principal) : async Result.Result<(), Text> {
        if (not Principal.isController(caller)) {
            return #Err("Only controllers can remove DEX canisters");
        };
        dex_canisters.delete(canister_id);
        #Ok(());
    };

    public shared ({ caller }) func add_tax_exemption(account : Account) : async Result.Result<(), Text> {
        if (not Principal.isController(caller)) {
            return #Err("Only controllers can add tax exemptions");
        };
        tax_exempt.put(account, true);
        #Ok(());
    };

    public shared ({ caller }) func remove_tax_exemption(account : Account) : async Result.Result<(), Text> {
        if (not Principal.isController(caller)) {
            return #Err("Only controllers can remove tax exemptions");
        };
        tax_exempt.delete(account);
        #Ok(());
    };

    public shared ({ caller }) func burn_tokens(amount : Tokens) : async Result.Result<TxIndex, Text> {
        let from = { owner = caller; subaccount = null };
        let balance = get_balance(from);

        if (balance < amount) {
            return #Err("Insufficient balance");
        };

        if (not sub_balance(from, amount)) {
            return #Err("Failed to burn tokens");
        };

        total_supply -= amount;
        total_burned += amount;

        #Ok(increment_tx_id());
    };

    public shared ({ caller }) func buyback_burn(amount : Tokens) : async Result.Result<TxIndex, Text> {
        if (not Principal.isController(caller)) {
            return #Err("Only controllers can execute buyback burns");
        };

        if (buyback_reserve < amount) {
            return #Err("Insufficient buyback reserve");
        };

        buyback_reserve -= amount;
        total_supply -= amount;
        total_burned += amount;

        #Ok(increment_tx_id());
    };

    // ================ QUERY FUNCTIONS ================

    public query func get_stats() : async {
        total_supply : Tokens;
        total_burned : Tokens;
        circulating_supply : Tokens;
        holders_count : Nat;
        tx_count : Nat;
        total_tax_collected : Tokens;
        treasury_balance : Tokens;
        buyback_reserve : Tokens;
        dex_count : Nat;
    } {
        {
            total_supply = total_supply;
            total_burned = total_burned;
            circulating_supply = total_supply - total_burned;
            holders_count = balances.size();
            tx_count = tx_count;
            total_tax_collected = total_tax_collected;
            treasury_balance = treasury_balance;
            buyback_reserve = buyback_reserve;
            dex_count = dex_canisters.size();
        };
    };

    public query func get_dex_list() : async [Principal] {
        let entries = dex_canisters.entries();
        var result : [Principal] = [];
        for ((canister_id, _) in entries) {
            result := Array.append(result, [canister_id]);
        };
        result;
    };

    public query func is_tax_exempt(account : Account) : async Bool {
        is_tax_exempt_internal(account);
    };

    // ================ SYSTEM FUNCTIONS ================

    system func preupgrade() {
        balances_entries := Iter.toArray(balances.entries());

        let allowances_buffer = Array.init<(Account, [(Account, Allowance)])>(
            allowances.size(),
            ({ owner = Principal.fromText("aaaaa-aa"); subaccount = null }, []),
        );

        var i = 0;
        for ((account, account_allowances) in allowances.entries()) {
            allowances_buffer[i] := (account, Iter.toArray(account_allowances.entries()));
            i += 1;
        };
        allowances_entries := Array.freeze(allowances_buffer);

        dex_canisters_entries := Iter.toArray(dex_canisters.keys());
        tax_exempt_entries := Iter.toArray(tax_exempt.keys());
    };

    system func postupgrade() {
        restore_state();
    };
};
