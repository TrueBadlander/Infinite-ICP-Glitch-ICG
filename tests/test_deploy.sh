#!/bin/bash
set -ex

# Use existing identities (they already exist from previous runs)
dfx identity use alice

ALICE_PRINCIPAL=$(dfx identity get-principal)

dfx identity use bob

BOB_PRINCIPAL=$(dfx identity get-principal)

dfx identity use charlie

CHARLIE_PRINCIPAL=$(dfx identity get-principal)

dfx identity use testID

ADMIN_PRINCIPAL=$(dfx identity get-principal)


#Deploy the canister (use --no-wallet so identity is the caller/owner)
dfx deploy token --no-wallet --argument "(opt record {icrc1 = opt record {
  name = opt \"Test Token\";
  symbol = opt \"TTT\";
  logo = opt \"data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMSIgaGVpZ2h0PSIxIiB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciPjxyZWN0IHdpZHRoPSIxMDAlIiBoZWlnaHQ9IjEwMCUiIGZpbGw9InJlZCIvPjwvc3ZnPg==\";
  decimals = 8;
  fee = opt variant { Fixed = 10000};
  minting_account = opt record{
    owner = principal \"$ADMIN_PRINCIPAL\";
    subaccount = null;
  };
  max_supply = null;
  min_burn_amount = opt 10000;
  max_memo = opt 64;
  advanced_settings = null;
  metadata = null;
  fee_collector = null;
  transaction_window = null;
  permitted_drift = null;
  max_accounts = opt 100000000;
  settle_to_accounts = opt 99999000;
}; 
icrc2 = opt record{
  max_approvals_per_account = opt 10000;
  max_allowance = opt variant { TotalSupply = null};
  fee = opt variant { ICRC1 = null};
  advanced_settings = null;
  max_approvals = opt 10000000;
  settle_to_approvals = opt 9990000;
}; 
icrc3 = record {
  maxActiveRecords = 3000;
  settleToRecords = 2000;
  maxRecordsInArchiveInstance = 100000000;
  maxArchivePages = 62500;
  archiveIndexType = variant {Stable = null};
  maxRecordsToArchive = 8000;
  archiveCycles = 20_000_000_000_000;
  supportedBlocks = vec {};
  archiveControllers = null;
};
icrc4 = opt record {
  max_balances = opt 200;
  max_transfers = opt 200;
  fee = opt variant { ICRC1 = null};
};})" --ic

ICRC_CANISTER=$(dfx canister id token)


echo $ICRC_CANISTER

# init - must be called as admin (icrc_deployer)
dfx identity use testID
dfx canister call token admin_init --ic

# Get Name
dfx canister call token icrc1_name  --query --ic

# Get Symbol
dfx canister call token icrc1_symbol  --query --ic

# Get Decimals
dfx canister call token icrc1_decimals  --query --ic

# Get Fee
dfx canister call token icrc1_fee  --query --ic

# Get Metadata
dfx canister call token icrc1_metadata  --query --ic

# Set the Logo
#dfx canister call token admin_update_icrc1 '(vec { variant { UpdateLedgerInfoRequest

# Mint Tokens
dfx canister call token icrc1_transfer "(record {
  memo = null; 
  created_at_time=null;
  from_subaccoint = null;
  amount = 100000000000;
  to = record { 
    owner = principal \"$ALICE_PRINCIPAL\";
    subaccount = null;
  };
  fee = null
})" --ic

# Get total supply
dfx canister call token icrc1_total_supply  --query --ic

# Get minting account
dfx canister call token icrc1_minting_account  --query --ic

# Get suported standards
dfx canister call token icrc1_supported_standards  --query --ic

# Get alice balance
dfx canister call token icrc1_balance_of "(record { 
    owner = principal \"$ALICE_PRINCIPAL\";
    subaccount = null;
  })" --query --ic

dfx identity use alice

# Transfer 500 tokens to bob balance
dfx canister call token icrc1_transfer "(record { 
  memo = null; 
  created_at_time=null;
  amount = 50000000000;
  from_subaccoint = null;
  to = record { 
    owner = principal \"$BOB_PRINCIPAL\";
    subaccount = null;
  };
  fee = opt 10000;
})" --ic
 
# Get alice balance
dfx canister call token icrc1_balance_of "(record { 
  owner = principal \"$ALICE_PRINCIPAL\";
  subaccount = null;
})" --query --ic


# Get bob balance
dfx canister call token icrc1_balance_of "(record { 
  owner = principal \"$BOB_PRINCIPAL\";
  subaccount = null;
})" --query --ic


# bob approves alice to spend
dfx identity use bob

dfx canister call token icrc2_approve "(record { 
  memo = null; 
  created_at_time=null;
  amount = 25000000000;
  from_subaccount = null;
  expected_allowance = null;
  expires_at = null;
  spender = record { 
    owner = principal \"$ALICE_PRINCIPAL\";
    subaccount = null;
  };
  fee = opt 10000;
})" --ic

dfx canister call token icrc2_allowance "(record { 
  spender = record { 
    owner = principal \"$ALICE_PRINCIPAL\";
    subaccount = null;
  };
  account = record { 
    owner = principal \"$BOB_PRINCIPAL\";
    subaccount = null;
  };
  })" --query --ic

# Alice spends Bobs tokens to Charlie

dfx identity use alice

dfx canister call token icrc2_transfer_from "(record { 
  memo = null; 
  created_at_time=null;
  amount = 12500000000;
  spender_subaccoint = null;
  to = record { 
    owner = principal \"$CHARLIE_PRINCIPAL\";
    subaccount = null;
  };
  from = record { 
    owner = principal \"$BOB_PRINCIPAL\";
    subaccount = null;
  };
  fee = opt 10000;
})" --ic

# Get alice balance
dfx canister call token icrc1_balance_of "(record { 
  owner = principal \"$ALICE_PRINCIPAL\";
  subaccount = null;
})" --query --ic

# Get bob balance
dfx canister call token icrc1_balance_of "(record { 
  owner = principal \"$BOB_PRINCIPAL\";
  subaccount = null;
})" --query --ic

# Get charlie balance
dfx canister call token icrc1_balance_of "(record { 
  owner = principal \"$CHARLIE_PRINCIPAL\";
  subaccount = null;
})" --query --ic


#Bob Burns tokens
dfx identity use bob

dfx canister call token icrc1_transfer "(record { 
  memo = null; 
  created_at_time=null;
  amount = 100000000;
  from_subaccount = null;
  to = record { 
    owner = principal \"$ADMIN_PRINCIPAL\";
    subaccount = null;
  };
  fee = opt 10000;
})" --ic


#Revoke the approval
dfx canister call token icrc2_approve "(record { 
  memo = null; 
  created_at_time=null;
  amount = 0;
  from_subaccoint = null;
  expected_allowance = null;
  expires_at = null;
  spender = record { 
    owner = principal \"$ALICE_PRINCIPAL\";
    subaccount = null;
  };
  fee = opt 10000;
})" --ic

#Check it is removed

dfx canister call token icrc2_allowance "(record { 
  spender = record { 
    owner = principal \"$ALICE_PRINCIPAL\";
    subaccount = null;
  };
  account = record { 
    owner = principal \"$BOB_PRINCIPAL\";
    subaccount = null;
  };
  })" --query --ic  

# Get the ledger
dfx canister call token icrc3_get_blocks "(vec {record { start = 0; length = 1000}})" --query --ic


#Get the archive log
dfx canister call token icrc3_get_archives "(record {from = null})" --query --ic

#Get the tip
dfx canister call token icrc3_get_tip_certificate  --query --ic 