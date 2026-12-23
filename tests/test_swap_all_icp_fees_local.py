#!/usr/bin/env python3
"""Scenario test: swap(#ICPToICG, 0) must budget approval + transfer fees so pool precondition succeeds."""

import json
from local_policy_harness import Replica, call, run


SWAP_FEE_LEDGER_MO = """
import Principal "mo:base/Principal";

actor class SwapFeeLedger() = this {
  var indexerCanister : Principal = Principal.fromText("aaaaa-aa");
  var bal : Nat = 100_000_000;
  var approveCount : Nat = 0;

  public func set_indexer(p : Principal) : async () {
    indexerCanister := p;
  };

  public func set_balance(v : Nat) : async () {
    bal := v;
  };

  public query func get_approve_count() : async Nat { approveCount };

  public query func icrc1_balance_of(_acc : { owner : Principal; subaccount : ?Blob }) : async Nat {
    bal;
  };

  public func icrc2_approve(args : {
    from_subaccount : ?Blob;
    spender : { owner : Principal; subaccount : ?Blob };
    amount : Nat;
    expected_allowance : ?Nat;
    expires_at : ?Nat64;
    fee : ?Nat;
    memo : ?Blob;
    created_at_time : ?Nat64;
  }) : async { #Ok : Nat; #Err : Any } {
    approveCount += 1;
    if (bal < 10_000) {
      return #Err(#InsufficientFunds({ balance = bal }));
    };
    bal -= 10_000;
    #Ok(approveCount);
  };

  public func debit_for_swap(amount : Nat, fee : Nat) : async Bool {
    let total = amount + fee;
    if (bal < total) {
      false;
    } else {
      bal -= total;
      true;
    };
  };
};
"""

FEE_GUARD_POOL_MO = """
import Char "mo:base/Char";
import Nat "mo:base/Nat";
import Nat32 "mo:base/Nat32";
import Principal "mo:base/Principal";
import Text "mo:base/Text";

actor class FeeGuardPool(ledgerCanister : Principal) = this {
  var lastAmountIn : Nat = 0;

  type ResultNat = { #ok : Nat; #err : Error };
  type Error = {
    #CommonError;
    #InternalError : Text;
    #UnsupportedToken : Text;
    #InsufficientFunds;
  };
  type DepositAndSwapArgs = {
    amountIn : Text;
    zeroForOne : Bool;
    amountOutMinimum : Text;
    tokenInFee : Nat;
    tokenOutFee : Nat;
  };
  type WithdrawArgs = { token : Text; amount : Nat; fee : Nat };
  type SwapArgs = { amountIn : Text; zeroForOne : Bool; amountOutMinimum : Text };
  type LedgerActor = actor {
    icrc1_balance_of : ({ owner : Principal; subaccount : ?Blob }) -> async Nat;
    debit_for_swap : (Nat, Nat) -> async Bool;
  };

  func parseNat(s : Text) : Nat {
    var acc : Nat = 0;
    for (c in s.chars()) {
      let n = Char.toNat32(c);
      if (n >= 48 and n <= 57) {
        acc := acc * 10 + Nat32.toNat(n - 48);
      };
    };
    acc;
  };

  public query func get_last_amount_in() : async Nat { lastAmountIn };

  public query func quote(_args : SwapArgs) : async ResultNat {
    #ok(50_000_000);
  };

  public func depositFromAndSwap(args : DepositAndSwapArgs) : async ResultNat {
    let amt = parseNat(args.amountIn);
    lastAmountIn := amt;
    let ledger : LedgerActor = actor(Principal.toText(ledgerCanister));
    let ok = await ledger.debit_for_swap(amt, args.tokenInFee);
    if (not ok) {
      #err(#InsufficientFunds);
    } else {
      #ok(50_000_000);
    };
  };

  public func withdraw(args : WithdrawArgs) : async ResultNat {
    #ok(args.amount);
  };
};
"""


def main():
    with Replica() as work:
        run(work, "deploy", "--network", "local", "--no-wallet", "icg_ledger", "--argument", "(null)")
        run(work, "deploy", "--network", "local", "--no-wallet", "indexer")
        icg = run(work, "canister", "--network", "local", "id", "icg_ledger")
        indexer = run(work, "canister", "--network", "local", "id", "indexer")

        dfx_json_path = work / "dfx.json"
        dfx_cfg = json.loads(dfx_json_path.read_text())
        (work / "SwapFeeLedger.mo").write_text(SWAP_FEE_LEDGER_MO)
        (work / "FeeGuardPool.mo").write_text(FEE_GUARD_POOL_MO)
        dfx_cfg["canisters"]["swap_fee_ledger"] = {"type": "motoko", "main": "SwapFeeLedger.mo"}
        dfx_cfg["canisters"]["fee_guard_pool"] = {"type": "motoko", "main": "FeeGuardPool.mo"}
        dfx_json_path.write_text(json.dumps(dfx_cfg, indent=2))

        run(work, "deploy", "--network", "local", "--no-wallet", "swap_fee_ledger")
        icp_ledger = run(work, "canister", "--network", "local", "id", "swap_fee_ledger")
        run(work, "deploy", "--network", "local", "--no-wallet", "fee_guard_pool", "--argument", f'(principal "{icp_ledger}")')
        pool = run(work, "canister", "--network", "local", "id", "fee_guard_pool")

        call(work, "swap_fee_ledger", "set_indexer", f'(principal "{indexer}")')
        call(work, "indexer", "admin_set_token_canister", f'(principal "{icg}")')
        call(work, "indexer", "admin_set_icp_canister", f'(principal "{icp_ledger}")')
        call(work, "indexer", "admin_configure_swap", f'(principal "{pool}", principal "{icp_ledger}", 1, 1)')
        call(work, "indexer", "admin_set_token_fees", "(10_000, 10_000)")

        # 1. With 40_000 e8s (input would be 10_000 <= pool fee), swap(#ICPToICG, 0) must reject BEFORE any approve
        call(work, "swap_fee_ledger", "set_balance", "(40_000)")
        low_res = call(work, "indexer", "swap", "(variant { ICPToICG }, 0)")
        assert "err" in low_res, f"Expected low-balance swap-all to reject, got {low_res}"
        approvals_after_reject = int(call(work, "swap_fee_ledger", "get_approve_count", query=True))
        assert approvals_after_reject == 0, f"Avoidable approve fee charged on low balance! count={approvals_after_reject}"

        # 2. With 100_000_000 e8s, swap(#ICPToICG, 0) budgets 99_970_000 and succeeds cleanly
        call(work, "swap_fee_ledger", "set_balance", "(100_000_000)")
        ok_res = call(work, "indexer", "swap", "(variant { ICPToICG }, 0)")
        assert "ok" in ok_res, f"Expected swap(#ICPToICG, 0) to succeed, got {ok_res}"
        last_in = int(call(work, "fee_guard_pool", "get_last_amount_in", query=True))
        rem_bal = int(call(work, "swap_fee_ledger", "icrc1_balance_of", f'(record {{ owner = principal "{indexer}"; subaccount = null }})', query=True))
        assert last_in == 99_970_000, f"Expected amountIn=99970000, got {last_in}"
        assert rem_bal == 0, f"Expected remaining balance 0 after exact fee budgeting, got {rem_bal}"
        print(f"PASS: swap(#ICPToICG, 0) budgeted all 3 fees (amountIn={last_in}, remaining={rem_bal})")


if __name__ == "__main__":
    main()
