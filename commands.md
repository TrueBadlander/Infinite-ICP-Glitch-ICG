dfx canister --network ic call indexer get_recent_events '(20)'

dfx canister --network ic call indexer admin_set_icp_canister '(principal "v3ibb-jaaaa-aaaap-qqgoq-cai")'

dfx canister --network ic call indexer admin_set_pool_canister '(principal "rm7cu-fiaaa-aaaar-qbyha-cai")'

dfx canister --network ic call indexer admin_start_swap_timer

dfx canister --network ic call token admin_remove_dex '(record { owner = principal "rm7cu-fiaaa-aaaar-qbyha-cai"; subaccount = null })'

dfx canister --network ic call tcg mint '(record { to = record { owner = principal "udbuc-haaaa-aaaap-qqgkq-cai"; subaccount = null }; amount = 10_000_000_000 : nat; memo = null })'

dfx canister --network ic call token admin_add_dex '(principal "rm7cu-fiaaa-aaaar-qbyha-cai")'

dfx canister --network ic call token admin_remove_dex '(principal "qlrec-zaaaa-aaaal-asrja-cai")'