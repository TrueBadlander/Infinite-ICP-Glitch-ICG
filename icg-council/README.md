# ICG Council

Wallet linking and Telegram invitation services for the Badlands Council.

## Components

- `icg-auth-canister/`: Motoko canister for wallet ownership challenges and consent messages.
- `icg-access-api/`: Cloudflare Worker and D1 migrations for linked wallets, balance checks, and Telegram invitations.

The services live under `icg-council/` in this repository; the local API folder and npm package are `icg-access-api`. The deployed Worker is still named `icg-whale-api` in `wrangler.jsonc`, so its existing URL remains unchanged. The D1 database remains `icg-whale-db`. The frontend and standard ICRC index canister are maintained separately.

## Local development

Run the Council commands from the component directories below. The repository-root build and verification scripts target the Token and Indexer.

For the auth canister, enter `icg-auth-canister/`, install its dependencies with `mops install`, and compile with `dfx build --check icg_auth`. The checked-in canister ID identifies the existing mainnet deployment.

From `icg-access-api/`, install the locked dependencies with `npm ci`, then run `npx tsc --noEmit`. Apply the migrations to a local D1 database with `npx wrangler d1 migrations apply icg-whale-db --local`. `npm run dev` starts the local Worker.

The Worker expects `TELEGRAM_BOT_TOKEN` and `WHALE_CHAT_ID` as secrets. Keep local values in `.dev.vars`, which is excluded from Git. Configure `WHALE_THRESHOLD`, `AUTH_CANISTER_ID`, and the D1 binding in `wrangler.jsonc`. Review deployed resource names and IDs before running any deployment command.

A local Worker still uses the configured IC endpoints and Telegram API for external calls. Use test resources or mocks when exercising those routes.

## Verification and current limitations

- TypeScript and Motoko compiler checks passed during source preparation. Both SQL migrations applied to an empty in-memory SQLite database. The existing Vitest tests are still the generated Hello World examples and do not verify these endpoints.
- The browser supplies a random `user_id`; the API treats it as a bearer-like identifier rather than independently authenticating a Telegram user. Anyone who obtains it can act on that linked account.
- Cached invitations are returned until expiry before rechecking the current balance.
- NNS transfer verification searches only the latest 100 live transactions and can miss an older or archived proof.
- Auth nonces are transient; expiry is checked on use, but expired entries are not pruned.
- `burn_balance()` currently uses the deployed auth principal. Review that implementation before deploying a separate instance.

## References

The [Council implementation report](../docs/optimization_docs/Badlands%20Council,%20Multi-Wallet%20Verification%20%26%20ICRC-1%20Index.md) also covers the separately maintained frontend and standard ICRC index deployment. Its deployment observations are historical; the limitations above describe the current source.

[Cloudflare Workers documentation](https://developers.cloudflare.com/workers/) and [D1 CLI commands](https://developers.cloudflare.com/d1/cli-commands/).
