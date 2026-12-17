import HashMap "mo:base/HashMap";
import Principal "mo:base/Principal";
import Time "mo:base/Time";
import Text "mo:base/Text";

persistent actor {

  type Entry = { principal : Principal; ts : Int };

  // nonce -> who called verify() and when
  transient let store = HashMap.HashMap<Text, Entry>(16, Text.equal, Text.hash);

  // The user calls this from their wallet (Plug / Oisy / any ICRC wallet).
  // ICP guarantees msg.caller = the actual owner of the wallet — no way to fake it.
  public shared (msg) func verify(nonce : Text) : async () {
    if (Principal.toText(msg.caller) == "2vxsx-fae") { return };
    store.put(nonce, { principal = msg.caller; ts = Time.now() });
  };

  // The Cloudflare Worker calls this to confirm a principal actually verified a nonce.
  // Query call — fast, no state change.
  public query func check(nonce : Text, expected : Text) : async Bool {
    switch (store.get(nonce)) {
      case null { false };
      case (?entry) {
        // expire after 5 minutes (nanoseconds)
        if (Time.now() - entry.ts > 300_000_000_000) { return false };
        Principal.toText(entry.principal) == expected;
      };
    };
  };

  // Worker calls this after a successful verify to clean up the nonce.
  public shared func consume(nonce : Text) : async () {
    store.delete(nonce);
  };

  type Icrc21ConsentMessageMetadata = {
    language : Text;
    utc_offset_minutes : ?Int16;
  };

  type Icrc21DeviceSpec = {
    #GenericDisplay;
    #LineDisplay : {
      characters_per_line : Nat16;
      lines_per_page : Nat16;
    };
  };

  type Icrc21ConsentMessageSpec = {
    metadata : Icrc21ConsentMessageMetadata;
    device_spec : ?Icrc21DeviceSpec;
  };

  type Icrc21ConsentMessageRequest = {
    method : Text;
    arg : Blob;
    user_preferences : Icrc21ConsentMessageSpec;
  };

  type Icrc21LineDisplayPage = {
    lines : [Text];
  };

  type Icrc21ConsentMessage = {
    #GenericDisplayMessage : Text;
    #LineDisplayMessage : {
      pages : [Icrc21LineDisplayPage];
    };
  };

  type Icrc21ConsentInfo = {
    consent_message : Icrc21ConsentMessage;
    metadata : Icrc21ConsentMessageMetadata;
  };

  type Icrc21ErrorInfo = {
    description : Text;
  };

  type Icrc21Error = {
    #UnsupportedCanisterCall : Icrc21ErrorInfo;
    #ConsentMessageUnavailable : Icrc21ErrorInfo;
    #InsufficientPayment : Icrc21ErrorInfo;
    #GenericError : {
      error_code : Nat;
      description : Text;
    };
  };

  type Icrc21ConsentMessageResponse = {
    #Ok : Icrc21ConsentInfo;
    #Err : Icrc21Error;
  };

  // Required by OISY (ICRC-21) to display a human-readable approval prompt.
  public shared func icrc21_canister_call_consent_message(req : Icrc21ConsentMessageRequest) : async Icrc21ConsentMessageResponse {
    if (req.method != "verify") {
      return #Err(#UnsupportedCanisterCall({ description = "Unsupported method: " # req.method }));
    };
    #Ok({
      consent_message = #GenericDisplayMessage("Verify wallet ownership for ICG Badlands Council.");
      metadata = {
        language = "en";
        utc_offset_minutes = null;
      };
    });
  };

  type IcgAccount = {
    owner : Principal;
    subaccount : ?Blob;
  };

  type BurnArgs = {
    amount : Nat;
    created_at_time : ?Nat64;
    from_subaccount : ?Blob;
    memo : ?Blob;
  };

  type BurnResult = {
    #Ok : Nat;
    #Err : {};
  };

  // Burns any ICG accumulated in this canister from NNS verification micro-transfers.
  public shared func burn_balance() : async ?Nat {
    let ledger : actor {
      icrc1_balance_of : (IcgAccount) -> async Nat;
      burn : (BurnArgs) -> async BurnResult;
    } = actor("vrmdm-paaaa-aaaae-ahdvq-cai");

    let bal = await ledger.icrc1_balance_of({
      owner = Principal.fromText("2hs7c-xaaaa-aaaaj-a7aoa-cai");
      subaccount = null;
    });
    if (bal < 10_000) { return null };

    switch (await ledger.burn({
      amount = bal;
      created_at_time = null;
      from_subaccount = null;
      memo = null;
    })) {
      case (#Ok(txId)) { ?txId };
      case (#Err(_)) { null };
    };
  };

}
