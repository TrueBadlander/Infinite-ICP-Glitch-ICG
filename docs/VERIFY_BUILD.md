# Canister Build Verification

The verification script builds the backend canisters in a standardized, isolated container, queries the IC mainnet for currently installed module hashes, and compares them. It makes no deployment or state-changing canister call.

## How to Run

### Standard Local Execution
Ensure Docker is running, then execute from the repository root:

```bash
./scripts/verify-build.sh
```

Everything runs inside an isolated container (`linux/amd64`):
- Standardized toolchain versions (`dfx 0.32.0`, `ic-mops 0.45.3`, `moc 0.14.14`).
- Canister bytecode compilation (`dfx build --network ic`).
- Mainnet hash queries directly from within the container.
- Verification of SHA-256 hashes for raw and gzip artifacts.

No local installation of `dfx`, `mops`, or Motoko is required on the host machine.

### Script Flags

- `--skip-build`: Skips the container build step and assumes the target image (`icg-build-compare:latest`) is already built and present locally. Useful in CI pipelines or local testing after an initial build.

```bash
./scripts/verify-build.sh --skip-build
```

## Exit Codes

| Code | Meaning |
| :--- | :--- |
| **0** | Build succeeded and all hashes match mainnet. |
| **1** | Build succeeded but one or more hashes differ from mainnet. |
| **2** | Tool or environment error: Docker not available, build failure, or query failure. |

> [!NOTE]
> A mismatch (exit 1) can occur due to unreleased local changes, pending canister upgrades, or toolchain version differences.

## Automated CI (GitHub Actions)

The workflow `.github/workflows/verify-build.yml` runs automatically on pushes to `main` and via manual `workflow_dispatch`:

- **Layer Caching:** Utilizes GitHub Actions cache (`type=gha`) via `docker/build-push-action` to cache container layers between runs, including system packages, DFX, and Motoko dependencies.
- **Single-Pass Build:** The workflow compiles and loads the container image with cache support, then invokes `./scripts/verify-build.sh --skip-build` to query mainnet and verify hashes without redundant compilation.
- **Step Summary:** Publishes a Markdown comparison table to the GitHub Actions Step Summary.
- **Error Handling:** Build/environment failures (exit 2) fail the CI run; hash mismatches (exit 1) generate a warning annotation while completing the job.

## Manual Inspection

Read the current on-chain module hashes directly:

```bash
dfx canister --network ic info velsb-oiaaa-aaaae-ahdwa-cai   # Indexer
dfx canister --network ic info vrmdm-paaaa-aaaae-ahdvq-cai   # Token
```

Build via Docker and inspect hashes manually:

```bash
docker build --platform linux/amd64 -f Dockerfile.reproducible -t icg-build-compare .
docker run --rm --platform linux/amd64 --entrypoint /bin/bash icg-build-compare -lc \
  'sha256sum /build/.dfx/ic/canisters/indexer/indexer.wasm \
             /build/.dfx/ic/canisters/indexer/indexer.wasm.gz \
             /build/.dfx/ic/canisters/icg_ledger/icg_ledger.wasm'
```
