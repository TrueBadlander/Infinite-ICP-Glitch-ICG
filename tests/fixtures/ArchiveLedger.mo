import Array "mo:base/Array";
import Error "mo:base/Error";
import Nat "mo:base/Nat";
import Principal "mo:base/Principal";
import Legacy "mo:icrc3-mo/legacy";

// A disposable test ledger. The callback types come from the pinned ICRC-3
// library, independently of the Indexer's Types.mo, to exercise Candid decoding.
actor ArchiveLedger {
  type Range = { start : Nat; length : Nat };
  type Holding = { account : Legacy.Account; balance : Nat };

  stable var history : [Legacy.Transaction] = [];
  stable var liveStart : Nat = 0;
  stable var ranges : [Range] = [];
  stable var holdings : [Holding] = [];
  stable var pageLimit : Nat = 1_000;
  stable var rejectFrom : ?Nat = null;
  stable var emptyFrom : ?Nat = null;
  stable var failBalances : Bool = false;
  stable var shortBalances : Bool = false;

  public shared func set_history(
    transactions : [Legacy.Transaction], firstLive : Nat, archives : [Range], balances : [Holding]
  ) : async () {
    history := transactions;
    liveStart := firstLive;
    ranges := archives;
    holdings := balances;
  };

  public shared func set_faults(
    limit : Nat, rejectAt : ?Nat, emptyAt : ?Nat, rejectBalances : Bool, truncateBalances : Bool
  ) : async () {
    pageLimit := limit;
    rejectFrom := rejectAt;
    emptyFrom := emptyAt;
    failBalances := rejectBalances;
    shortBalances := truncateBalances;
  };

  public shared func repeat_mint(owner : Principal, count : Nat, firstLive : Nat) : async () {
    let account = { owner = owner; subaccount = null };
    let transaction : Legacy.Transaction = {
      kind = "mint";
      timestamp = 0;
      mint = ?{ to = account; amount = 1; memo = null; created_at_time = null };
      transfer = null;
      burn = null;
      approve = null;
    };
    history := Array.tabulate<Legacy.Transaction>(count, func(_) { transaction });
    liveStart := firstLive;
    ranges := [{ start = 0; length = firstLive }];
    holdings := [{ account = account; balance = count }];
  };

  public shared query func get_transactions(args : Legacy.GetBlocksRequest) : async Legacy.GetTransactionsResponse {
    let first = Nat.max(args.start, liveStart);
    let end = Nat.min(args.start + args.length, history.size());
    let count = if (end > first) end - first else 0;
    {
      // Match Token.mo: first_index is the global retained boundary, while the
      // live array may begin later at args.start.
      first_index = liveStart;
      log_length = history.size();
      transactions = Array.tabulate<Legacy.Transaction>(count, func(i) { history[first + i] });
      archived_transactions = Array.map<Range, Legacy.LegacyArchivedRange>(ranges, func(range) {
        { start = range.start; length = range.length; callback = get_archive_transactions }
      });
    }
  };

  public shared query func get_archive_transactions(args : Legacy.GetBlocksRequest) : async Legacy.GetArchiveTransactionsResponse {
    switch (rejectFrom) {
      case (?index) {
        if (args.start >= index) throw Error.reject("Injected archive failure");
      };
      case (null) {};
    };
    switch (emptyFrom) {
      case (?index) {
        if (args.start >= index) return { transactions = [] };
      };
      case (null) {};
    };
    let end = Nat.min(args.start + Nat.min(args.length, pageLimit), Nat.min(liveStart, history.size()));
    let count = if (end > args.start) end - args.start else 0;
    { transactions = Array.tabulate<Legacy.Transaction>(count, func(i) { history[args.start + i] }) }
  };

  public shared func icrc4_balance_of_batch(args : { accounts : [Legacy.Account] }) : async [Nat] {
    if (failBalances) throw Error.reject("Injected balance failure");
    let count = if (shortBalances and args.accounts.size() > 0) args.accounts.size() - 1 else args.accounts.size();
    Array.tabulate<Nat>(count, func(i) {
      for (holding in holdings.vals()) {
        if (holding.account == args.accounts[i]) return holding.balance;
      };
      0
    })
  };
};
