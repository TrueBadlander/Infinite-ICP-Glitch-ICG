import Types "../Types";
import Principal "mo:base/Principal";
import Result "mo:base/Result";
import Nat "mo:base/Nat";

module SwapHelpers {
  // Type aliases for convenience
  type Account = Types.Account;
  type Token = Types.Token;
  type ICPLedger = Types.ICPLedger;
  type SwapPool = Types.SwapPool;
  type SwapArgs = Types.SwapArgs;
  
  // Get token balance for a specific token type
  // Note: indexerPrincipal must be passed from actor since modules can't use Principal.fromActor(this)
  public func get_token_balance(
    tokenType : { #ICG; #ICP },
    tokenCanister : Principal,
    indexerPrincipal : Principal
  ) : async Nat {
    let indexerAccount : Account = {
      owner = indexerPrincipal;
      subaccount = null;
    };
    
    switch (tokenType) {
      case (#ICG) {
        let tokenSvc : Token = actor (Principal.toText(tokenCanister));
        await tokenSvc.icrc1_balance_of(indexerAccount);
      };
      case (#ICP) {
        let icpLedger : ICPLedger = actor (Principal.toText(tokenCanister));
        await icpLedger.icrc1_balance_of(indexerAccount);
      };
    };
  };
  
  // Get swap quote before executing (optional, for slippage protection)
  public func get_swap_quote(
    pool : Principal,
    amountIn : Nat,
    zeroForOne : Bool
  ) : async ?Nat {
    let poolSvc : SwapPool = actor (Principal.toText(pool));
    
    // Convert Nat to Text
    let amountInText = Nat.toText(amountIn);
    
    let quoteResult = await poolSvc.quote({
      amountIn = amountInText;
      zeroForOne = zeroForOne;
      amountOutMinimum = "0";
    } : SwapArgs);
    
    switch (quoteResult) {
      case (#ok(amount)) ?amount;
      case (#err(_)) null;  // Quote failed, but continue anyway
    };
  };
  
  // Generic approval function for both ICG and ICP tokens (both support ICRC-2)
  // Note: log_debug and log_error functions must be passed since modules can't access actor's logging
  public func approve_token_spending(
    tokenType : { #ICG; #ICP },
    tokenCanister : Principal,
    pool : Principal,
    amount : Nat,
    tokenFee : Nat,
    logDebug : (Text) -> (),
    logError : (Text) -> ()
  ) : async Result.Result<Nat, Text> {
    let tokenName = switch (tokenType) {
      case (#ICG) "ICG";
      case (#ICP) "ICP";
    };
    logDebug("approve_token_spending [" # tokenName # "]: START");
    logDebug("approve_token_spending [" # tokenName # "]: token=" # Principal.toText(tokenCanister) # ", pool=" # Principal.toText(pool) # ", amount=" # Nat.toText(amount) # ", fee=" # Nat.toText(tokenFee));
    
    let poolAccount : Account = {
      owner = pool;
      subaccount = null;
    };
    
    // Calculate required allowance (amount + fee)
    let requiredAllowance = amount + tokenFee;
    logDebug("approve_token_spending [" # tokenName # "]: Required allowance: " # Nat.toText(requiredAllowance));
    
    // Call icrc2_approve on the appropriate actor
    let approveResult = switch (tokenType) {
      case (#ICG) {
        let tokenSvc : Token = actor (Principal.toText(tokenCanister));
        await tokenSvc.icrc2_approve({
          spender = poolAccount;
          amount = requiredAllowance;
          expected_allowance = null;
          expires_at = null;
          fee = null;
          memo = null;
          created_at_time = null;
          from_subaccount = null;
        });
      };
      case (#ICP) {
        let icpLedger : ICPLedger = actor (Principal.toText(tokenCanister));
        await icpLedger.icrc2_approve({
          spender = poolAccount;
          amount = requiredAllowance;
          expected_allowance = null;
          expires_at = null;
          fee = null;
          memo = null;
          created_at_time = null;
          from_subaccount = null;
        });
      };
    };
    
    logDebug("approve_token_spending [" # tokenName # "]: Approve result received");
    switch (approveResult) {
      case (#Ok(allowance)) {
        logDebug("approve_token_spending [" # tokenName # "]: Approval successful, allowance: " # Nat.toText(allowance));
        #ok(allowance);
      };
      case (#Err(approveError)) {
        switch (approveError) {
          case (#Duplicate({ duplicate_of })) {
            // Duplicate means the approval was already processed, so we likely have an allowance
            logDebug("approve_token_spending [" # tokenName # "]: Duplicate approval (tx: " # Nat.toText(duplicate_of) # "), assuming allowance exists");
            #ok(requiredAllowance); // Return the required allowance as if it was approved
          };
          case (#BadFee({ expected_fee })) {
            let errorText = "Bad fee, expected: " # Nat.toText(expected_fee);
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#InsufficientFunds({ balance })) {
            let errorText = "Insufficient funds, balance: " # Nat.toText(balance);
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#AllowanceChanged({ current_allowance })) {
            let errorText = "Allowance changed, current: " # Nat.toText(current_allowance);
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#Expired({ ledger_time })) {
            let errorText = "Expired at ledger time: " # debug_show(ledger_time);
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#TooOld) {
            let errorText = "Too old";
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#CreatedInFuture({ ledger_time })) {
            let errorText = "Created in future, ledger time: " # debug_show(ledger_time);
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#TemporarilyUnavailable) {
            let errorText = "Temporarily unavailable";
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
          case (#GenericError({ error_code; message })) {
            let errorText = "Generic error " # Nat.toText(error_code) # ": " # message;
            logError("approve_token_spending [" # tokenName # "]: Approval failed: " # errorText);
            #err(errorText);
          };
        };
      };
    };
  };
};
