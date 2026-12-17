**Author:** Youssef Rady | **Scope:** `icg_auth` (`icg-auth-canister`), `icg-whale-api` (Cloudflare Worker + D1), `frontend` (`WhaleClubTab`, `EmissionConsole`), and `icg_index` (`dfx.json`)

**Status:** Deployed on IC mainnet (`icg_auth`, `icg_index`) and Cloudflare Workers (`icg-whale-api`); frontend edits built and verified locally with `npm run build` pending final frontend deployment.

---

## Overview

This document covers the architecture and implementation of the **Badlands Council** gated Telegram access system (**Council Access** tab) and the deployment of the standard **ICRC-1 Index Canister** (`icg_index`) for `$ICG`.

Users prove ownership of one or more ICP principals—across **Plug**, **OISY**, and **NNS / Other Wallets**—to aggregate their `$ICG` balances.
Once combined holdings meet `WHALE_THRESHOLD` (`10,000,000 ICG` / `1000000000000000` e8s), the backend issues a unique, single-use, 15-minute Telegram invite link to **The Badlands Council** private group. In parallel, `icg_index` provides ICRC-106 transaction history indexing with a 60-second polling timer to prevent cycle exhaustion.

| § | Area | Implementation | Deployed Resource / File |
| --- | --- | --- | --- |
| 1 | Auth Canister (`icg_auth`) | On-chain nonce proof (`verify`, `check`, `consume`), ICRC-21 consent (`icrc21_canister_call_consent_message`), and `burn_balance()` | `2hs7c-xaaaa-aaaaj-a7aoa-cai` ([main.mo](../../icg-council/icg-auth-canister/src/main.mo)) |
| 2 | Gatekeeper API (`icg-whale-api`) | Cloudflare Worker + D1 database (`nonces`, `wallets`, `invitations`) + Telegram Bot API (`createChatInviteLink`) | `icg-whale-api.infiniteicpglitch.workers.dev` ([index.ts](../../icg-council/icg-access-api/src/index.ts)) |
| 3 | NNS / Other Wallet Proof | Micro-transfer challenge (`0.00100001`–`0.00199999 ICG`) verified against `icg_ledger.get_transactions` | [challenge.ts](../../icg-council/icg-access-api/src/routes/challenge.ts), [icp.ts](../../icg-council/icg-access-api/src/lib/icp.ts) |
| 4 | Frontend UI & Hero Links | `Council Access` tab (`Badlands Council`), Plug/OISY/NNS flows, and updated `View chart / X / Telegram` links | `frontend/components/WhaleClubTab.tsx`, `frontend/components/EmissionConsole.tsx` |
| 5 | Standard Index Canister (`icg_index`) | Official `ic-icrc1-index-ng` Wasm (`60s` sync interval) registered via `icrc106_get_index_principal` | `ahmaw-tiaaa-aaaae-ahh3q-cai` (`dfx.json`) |

---

## 1. System Architecture

```mermaid
flowchart TD
  User["User Browser (Next.js Frontend)"] -->|"1. Connect Plug / OISY"| Wallets["Plug Extension / OISY Signer"]
  User -->|"2. POST /auth/challenge, /wallets/*, /invites/claim"| Worker["Cloudflare Worker (icg-whale-api)"]
  Wallets -->|"verify(nonce) + icrc21_canister_call_consent_message"| AuthCanister["icg_auth Canister (2hs7c-xaaaa-aaaaj-a7aoa-cai)"]
  User -->|"3. NNS Micro-Transfer (0.001xxxxx ICG)"| Ledger["ICG Ledger (vrmdm-paaaa-aaaae-ahdvq-cai)"]
  AuthCanister -.->|"burn_balance() calls ledger.burn()"| Ledger
  Worker -->|"Read/Write nonces, wallets, invitations"| D1["Cloudflare D1 (icg-whale-db)"]
  Worker -->|"check(nonce, principal) / consume(nonce)"| AuthCanister
  Worker -->|"icrc1_balance_of & get_transactions"| Ledger
  Worker -->|"createChatInviteLink (member_limit: 1, exp: 15m)"| Telegram["Telegram Bot API (Badlands Gatekeeper)"]
  Telegram -->|"Single-use Invite Link"| TGGroup["The Badlands Council (Private Group)"]
  IndexNG["icg_index (ahmaw-tiaaa-aaaae-ahh3q-cai)"] -->|"Poll every 60s (retrieve_blocks)"| Ledger
  Ledger -->|"icrc106_get_index_principal()"| IndexNG
```

---

## 2. Authentication & Verification Flows

Two complementary ownership-proof mechanisms are supported so users are not restricted to a single wallet type.

### 2.1 Plug & OISY (On-Chain Canister Call)

1. The frontend calls `POST /auth/challenge` with `{ user_id }` and receives a random `challenge_id` and 64-char hex `nonce` (300s TTL in D1).
2. The wallet signs an update call to `icg_auth.verify(nonce)`.
   - `icg_auth` ignores anonymous callers (`2vxsx-fae`) and records `nonce -> { principal = msg.caller; ts = Time.now() }` in transient `HashMap` storage (5-minute validity).
   - For **OISY**, the signer calls `icrc21_canister_call_consent_message` on `icg_auth` before prompting the user: `"Verify wallet ownership for ICG Badlands Council."`
   - In the frontend (`frontend/services/whaleWallets.ts`), `OisyAuthWallet.connectWithCloseGuard()` watches both `popup.closed` and main-window `focus` events so closing the OISY popup early resets the UI instead of hanging.
3. The frontend calls `POST /wallets/verify`, and the Worker confirms ownership via `icg_auth.check(nonce, principal)`, deletes the nonce in D1 + calls `consume(nonce)`, queries `icrc1_balance_of`, and persists `(user_id, principal, provider)` in D1.

### 2.2 NNS / Other Wallet (Ledger Micro-Transfer)

Because NNS (`nns.ic0.app`) does not expose an external dApp signer API and Internet Identity generates origin-specific principals, ownership is proven via an exact-amount micro-transfer:

```mermaid
sequenceDiagram
  participant U as User (Browser + NNS)
  participant W as Cloudflare Worker (icg-whale-api)
  participant D as D1 (icg-whale-db)
  participant L as ICG Ledger (vrmdm-...)

  U->>W: POST /auth/challenge { user_id, provider: "nns", principal }
  W->>D: getPrincipalOwner(principal)
  W->>L: icrc1_balance_of(principal)
  Note over W: Rejects 409 if already claimed, 400 if balance < amount + 10_000 fee
  W->>D: Insert nonce "nns:principal:amountE8s:ts:rand" (600s TTL)
  W-->>U: { challenge_id, nns: { to: 2hs7c-..., amount_icg, balance } }
  Note over U: UI previews balance in top counter while Join stays locked
  U->>L: Send exact amount_icg to 2hs7c-xaaaa-aaaaj-a7aoa-cai
  U->>W: POST /wallets/verify { user_id, challenge_id, principal, provider: "nns" }
  W->>L: get_transactions (latest 100 blocks)
  Note over W: Match from == principal, to == 2hs7c-..., amount == amountE8s, ts >= createdAt - 60s
  W->>D: Delete nonce & insert wallet (provider: "nns")
  W-->>U: Updated WhaleSummary (eligible, total_balance, wallets)
```

> **Note on NNS funds:** Micro-transfers (`0.00100001`–`0.00199999 ICG`) sent to `2hs7c-xaaaa-aaaaj-a7aoa-cai` remain locked in `icg_auth` and can be formally burned on-chain at any time via `icg_auth.burn_balance()`, which queries its own ICG balance and calls `icg_ledger.burn()`.

---

## 3. Cloudflare Worker (`icg-whale-api`) & D1 Schema

- **Production URL:** `https://icg-whale-api.infiniteicpglitch.workers.dev`
- **Configuration:** [wrangler.jsonc](../../icg-council/icg-access-api/wrangler.jsonc)
  - `WHALE_THRESHOLD`: `"1000000000000000"` (`10,000,000 ICG` = 1% of 1B initial supply)
  - `AUTH_CANISTER_ID`: `"2hs7c-xaaaa-aaaaj-a7aoa-cai"`
  - `NNS_VERIFY_ADDRESS` (optional override; defaults to `AUTH_CANISTER_ID`)
- **Secrets (via `wrangler secret put`):** `TELEGRAM_BOT_TOKEN`, `WHALE_CHAT_ID`

### 3.1 D1 Database (`icg-whale-db`)

Defined in [0001_initial.sql](../../icg-council/icg-access-api/migrations/0001_initial.sql) and [0002_wallet_provider.sql](../../icg-council/icg-access-api/migrations/0002_wallet_provider.sql):

| Table | Purpose | Key Constraints |
| --- | --- | --- |
| `nonces` | Active challenge sessions (300s Plug/OISY, 600s NNS) | `nonce UNIQUE`, indexed on `user_id`, `expires_at` |
| `wallets` | Verified `(user_id, principal, provider)` links | `principal UNIQUE` (first account to claim a principal wins) |
| `invitations` | Cached Telegram invite link per `user_id` (15m TTL) | `user_id UNIQUE` (`ON CONFLICT` updates link on expiry) |

### 3.2 Worker Endpoints (`POST` JSON)

| Endpoint | Request Body | Behavior |
| --- | --- | --- |
| `/auth/challenge` | `{ user_id, provider?, principal? }` | Issues standard hex nonce or NNS micro-transfer instructions after checking duplicate claim & balance |
| `/wallets/verify` | `{ user_id, challenge_id, principal, provider }` | Verifies canister call or ledger transfer, stores wallet, returns aggregated `WhaleSummary` |
| `/wallets/list` | `{ user_id }` | Queries live `icrc1_balance_of` across all linked wallets, checks threshold & cached invite |
| `/wallets/remove` | `{ user_id, principal }` | Unlinks a principal owned by `user_id` and recomputes `WhaleSummary` |
| `/invites/claim` | `{ user_id }` | Re-verifies live aggregated balance `>= WHALE_THRESHOLD` and calls Telegram `createChatInviteLink` (`member_limit: 1`, `expire_date: +15m`) |

---

## 4. Frontend Changes

- **Environment config:** Created `.env.local` and `.env.production` with `NEXT_PUBLIC_WHALE_API_URL`, `NEXT_PUBLIC_AUTH_CANISTER_ID`, and `NEXT_PUBLIC_WHALE_THRESHOLD_ICG`.
- **Tab & Branding (`frontend/components/RewardsCalculator.tsx`, `frontend/components/WhaleClubTab.tsx`):**
  - Renamed the tab to **Council Access** and panel heading to **Badlands Council**.
  - Updated threshold copy to `Minimum to join: 10,000,000 ICG (1% of supply)` with early-updates description and CTA **Join Badlands Council** (hover `title` explains the 1% requirement when locked).
  - Unified borderless inline wallet picker with icons for **Plug**, **OISY**, and **NNS / Other Wallet**, plus live balance preview before transfer confirmation.
- **Hero Links (`frontend/components/EmissionConsole.tsx`):**
  - Replaced the desktop 3-block `>_ CHART / X / TELEGRAM` bar with a centered `View chart ↗` button and inline `X ↗` / `Telegram ↗` links sized and spaced to preserve viewport visibility of the `TopRecipientsCarousel` cards below.

---

## 5. Standard ICRC-1 Index Canister (`icg_index`)

To satisfy user requests for standard per-account transaction history (`get_account_transactions`) without burning excessive cycles:

- **Canister ID:** `ahmaw-tiaaa-aaaae-ahh3q-cai` (registered via `set_icrc106_index_principal` on `vrmdm-paaaa-aaaae-ahdvq-cai`)
- **Artifact Source (`dfx.json`):** Official `ic-icrc1-index-ng.wasm.gz` and `index-ng.did` from `ledger-suite-icrc-2026-03-09`
- **Polling Interval:** Configured with `retrieve_blocks_from_ledger_interval_seconds = opt 60`
  - **Call Rate:** 1,440 calls/day (`43,200` calls/month) vs `17,280`–`86,400` calls/day under 1–5s polling.
  - **Estimated Burn:** `~0.08T – 0.2T` cycles/month on a 13-node application subnet (~5–8 months per `1T` cycles).

---

## 6. Verification Observed

| Component | Check Performed | Observed Result |
| --- | --- | --- |
| `icg_auth` | `dfx deploy --ic` after ICRC-21 + `burn_balance()` edits | Upgraded `2hs7c-xaaaa-aaaaj-a7aoa-cai` cleanly |
| `icg-whale-api` | `npx tsc --noEmit` and `npx wrangler deploy` | Typecheck passed; D1 migrations `0001_initial.sql` & `0002_wallet_provider.sql` applied; deployed (`4a54c0c0-529a-4781-9adc-621f15599bb6`) |
| `icg_index` | `icrc106_get_index_principal '()'` and `status '()'` on mainnet | Returned `Ok(ahmaw-tiaaa-aaaae-ahh3q-cai)` and `num_blocks_synced = 4_097 : nat`; balance `368_034_076_152` cycles |
| `frontend` | `npx tsc --noEmit` & `npm run build` | Verified cleanly after NNS integration; subsequent UI polish edits in `WhaleClubTab.tsx` and `EmissionConsole.tsx` require a fresh `npm run build` before Juno deployment |
