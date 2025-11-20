import Principal "mo:base/Principal";
import Debug "mo:base/Debug";
import Time "mo:base/Time";
import Nat "mo:base/Nat";
import Result "mo:base/Result";
import Text "mo:base/Text";
import Types "Types";
import SwapHelpers "swap/SwapHelpers";
import SwapValidation "swap/SwapValidation";

// Tester canister that mirrors the Indexer swap workflow so we can
// exercise ICPSwap interactions without touching the full Indexer state.
shared persistent actor class Tester () = this {

  public type SwapDirection = Types.SwapDirection;
  public type ManualSwapResult = Types.ManualSwapResult;
  type ManualSwapOk = Types.ManualSwapOk;
  type SwapPool = Types.SwapPool;
  type DepositAndSwapArgs = Types.DepositAndSwapArgs;
  type SwapPoolError = Types.SwapPoolError;

  // === Basic configuration ===
  var owner : Principal = Principal.fromActor(this);
  var token_canister : ?Principal = null;
  var pool_canister : ?Principal = null;
  var icp_canister : ?Principal = null;

  var icg_token_fee : Nat = 10_000;
  var icp_token_fee : Nat = 10_000;
  var swap_threshold_amount : Nat = 10_000_000_000;
  var swap_zero_for_one : Bool = true;

  var last_swap_timestamp : Int = 0;
  var debug_mode : Bool = true;

  // === Admin helpers ===
  private func assert_owner(caller : Principal) : () {
    if (caller != owner and not Principal.isController(caller)) {
      Debug.trap("Unauthorized");
    };
  };

  private func log_debug(msg : Text) : () {
    if (debug_mode) {
      Debug.print("[Tester] " # msg);
    };
  };

  private func log_error(msg : Text) : () {
    Debug.print("[Tester][ERROR] " # msg);
  };

  // === Admin API ===
  public shared ({ caller }) func admin_set_owner(newOwner : Principal) : async () {
    assert_owner(caller);
    owner := newOwner;
  };

  public shared ({ caller }) func admin_set_token_canister(p : Principal) : async () {
    assert_owner(caller);
    token_canister := ?p;
  };

  public shared ({ caller }) func admin_set_pool_canister(p : Principal) : async () {
    assert_owner(caller);
    pool_canister := ?p;
  };

  public shared ({ caller }) func admin_set_icp_canister(p : Principal) : async () {
    assert_owner(caller);
    icp_canister := ?p;
  };

  public shared ({ caller }) func admin_set_token_fees(icgFee : Nat, icpFee : Nat) : async () {
    assert_owner(caller);
    icg_token_fee := icgFee;
    icp_token_fee := icpFee;
  };

  public shared ({ caller }) func admin_set_swap_threshold(amount : Nat) : async () {
    assert_owner(caller);
    swap_threshold_amount := amount;
  };

  public shared ({ caller }) func admin_set_swap_zero_for_one(flag : Bool) : async () {
    assert_owner(caller);
    swap_zero_for_one := flag;
  };

  public shared ({ caller }) func admin_set_debug_mode(flag : Bool) : async () {
    assert_owner(caller);
    debug_mode := flag;
  };

  public shared query func status() : async {
    owner : Principal;
    tokenCanister : ?Principal;
    poolCanister : ?Principal;
    icpCanister : ?Principal;
    icgFee : Nat;
    icpFee : Nat;
    swapThreshold : Nat;
    swapZeroForOne : Bool;
    lastSwapTimestamp : Int;
  } {
    {
      owner = owner;
      tokenCanister = token_canister;
      poolCanister = pool_canister;
      icpCanister = icp_canister;
      icgFee = icg_token_fee;
      icpFee = icp_token_fee;
      swapThreshold = swap_threshold_amount;
      swapZeroForOne = swap_zero_for_one;
      lastSwapTimestamp = last_swap_timestamp;
    };
  };

  // === Helper functions (ported from Indexer) ===
  private func get_canister_ids() : Result.Result<{ token : Principal; pool : Principal; icp : Principal }, Text> {
    let token = switch (token_canister) {
      case (?t) t;
      case (null) return #err("Token canister not configured");
    };
    let pool = switch (pool_canister) {
      case (?p) p;
      case (null) return #err("Pool canister not configured");
    };
    let icp = switch (icp_canister) {
      case (?i) i;
      case (null) return #err("ICP canister not configured");
    };
    #ok({ token; pool; icp });
  };

  private func get_token_balance(
    tokenType : { #ICG; #ICP },
    tokenCanister : Principal
  ) : async Nat {
    await SwapHelpers.get_token_balance(tokenType, tokenCanister, Principal.fromActor(this));
  };

  private func approve_token_spending(
    tokenType : { #ICG; #ICP },
    tokenCanister : Principal,
    pool : Principal,
    amount : Nat,
    tokenFee : Nat
  ) : async Result.Result<Nat, Text> {
    await SwapHelpers.approve_token_spending(
      tokenType,
      tokenCanister,
      pool,
      amount,
      tokenFee,
      log_debug,
      log_error
    );
  };

  private func validate_swap_preconditions(
    direction : SwapDirection,
    requestedAmount : Nat,
    balance : Nat,
    tokenFee : Nat,
    threshold : ?Nat
  ) : Result.Result<Nat, Text> {
    SwapValidation.validate_swap_preconditions(direction, requestedAmount, balance, tokenFee, threshold);
  };

  private func format_swap_error(e : SwapPoolError) : Text {
    SwapValidation.format_swap_error(e);
  };

  // === Swap API ===
  public shared ({ caller }) func swap(
    direction : SwapDirection,
    amount : Nat
  ) : async ManualSwapResult {
    let directionName = switch (direction) {
      case (#ICGToICP) "ICG → ICP";
      case (#ICPToICG) "ICP → ICG";
    };

    log_debug("=== tester.swap [" # directionName # "] START ===");
    log_debug("Requested amount (base units): " # Nat.toText(amount));
    log_debug("Caller: " # Principal.toText(caller));

    let canisterIds = switch (get_canister_ids()) {
      case (#ok(ids)) ids;
      case (#err(msg)) {
        log_error("Configuration error: " # msg);
        return #err(msg);
      };
    };

    let (tokenInType, _tokenOutType, tokenInCanister, tokenInFee, tokenOutFee, zeroForOne, threshold) = switch (direction) {
      case (#ICGToICP) {
        (#ICG : { #ICG; #ICP }, #ICP, canisterIds.token, icg_token_fee, icp_token_fee, swap_zero_for_one, ?swap_threshold_amount);
      };
      case (#ICPToICG) {
        (#ICP : { #ICG; #ICP }, #ICG, canisterIds.icp, icp_token_fee, icg_token_fee, false, null);
      };
    };

    log_debug("Fetching token balance...");
    let balance = await get_token_balance(tokenInType, tokenInCanister);
    log_debug("Balance: " # Nat.toText(balance));

    log_debug("Validating swap preconditions...");
    let grossSwapAmount = switch (validate_swap_preconditions(direction, amount, balance, tokenInFee, threshold)) {
      case (#ok(okAmount)) {
        log_debug("Swapping amount: " # Nat.toText(okAmount));
        okAmount;
      };
      case (#err(msg)) {
        log_error("Swap validation failed: " # msg);
        return #err(msg);
      };
    };

    var swapAmountGross = grossSwapAmount;
    var swapNetAmount = grossSwapAmount;

    if (direction == #ICGToICP) {
      if (swapAmountGross <= icg_token_fee) {
        return #err(
          "ICG amount too low after deducting transfer fee. Amount: "
          # Nat.toText(swapAmountGross)
          # ", Fee: "
          # Nat.toText(icg_token_fee)
        );
      };
      swapNetAmount := Nat.sub(swapAmountGross, icg_token_fee);
    };

    let minAmountOut = 0;
    let quoteAmount : ?Nat = null;

    log_debug(
      "Swap amount (net): "
      # Nat.toText(swapNetAmount)
      # ", Swap amount (gross): "
      # Nat.toText(swapAmountGross)
    );

    log_debug("Approving pool to spend tokens...");
    let approveResult = await approve_token_spending(
      tokenInType,
      tokenInCanister,
      canisterIds.pool,
      swapNetAmount,
      tokenInFee
    );

    switch (approveResult) {
      case (#ok(allowance)) {
        log_debug("Approval successful. Allowance: " # Nat.toText(allowance));
        let poolSvc : SwapPool = actor (Principal.toText(canisterIds.pool));
        let swapResult = await poolSvc.depositFromAndSwap({
          tokenInFee = tokenInFee;
          amountIn = Nat.toText(swapNetAmount);
          zeroForOne = zeroForOne;
          amountOutMinimum = Nat.toText(minAmountOut);
          tokenOutFee = tokenOutFee;
        } : DepositAndSwapArgs);

        switch (swapResult) {
          case (#ok(txIdOrAmount)) {
            log_debug("Swap SUCCESS! TxID/Amount: " # Nat.toText(txIdOrAmount));
            last_swap_timestamp := Time.now();

            let (icgAmount, icpAmount) = switch (direction) {
              case (#ICGToICP) {
                let icpReceived = switch (quoteAmount) {
                  case (?quote) quote;
                  case (null) txIdOrAmount;
                };
                (swapNetAmount, icpReceived);
              };
              case (#ICPToICG) {
                (txIdOrAmount, swapNetAmount);
              };
            };

            #ok({
              icgAmount = icgAmount;
              icpReceived = icpAmount;
              transactionId = txIdOrAmount;
            } : ManualSwapOk);
          };
          case (#err(e)) {
            let errorText = format_swap_error(e);
            log_error("Swap ERROR: " # errorText);
            #err(errorText);
          };
        };
      };
      case (#err(e)) {
        log_error("Approval ERROR: " # e);
        #err("Approval failed: " # e);
      };
    };
  };
};
