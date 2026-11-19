# Compare local canister builds with mainnet

The script builds the two backend canisters from the current checkout, reads their current mainnet module hashes, and compares them. It makes no deployment or state-changing canister call.

## Run the comparison

Install `dfx` and Docker, then run from the repository root:

```bash
./scripts/verify-build.sh
```

The script exits with status 0 only when **both** modules match. It exits nonzero if a build, mainnet read, or hash comparison fails. It compares both raw and gzip Indexer artifacts because `dfx.json` sets `gzip: true` for the Indexer. The token canister uses its raw Wasm artifact.

A match means the built bytes match the modules installed **at the time of the query**. A mismatch needs investigation: this checkout may contain changes that have not been deployed, the canister may have been upgraded, or the local build environment may differ from the release environment. Do not label a mismatch as a deployment fault without checking those causes.

## Manual inspection

Read the current module hashes:

```bash
dfx canister --network ic info velsb-oiaaa-aaaae-ahdwa-cai
dfx canister --network ic info vrmdm-paaaa-aaaae-ahdvq-cai
```

Build the same artifacts:

```bash
docker build --platform linux/amd64 -f Dockerfile.reproducible -t icg-build-compare .
docker run --rm --platform linux/amd64 --entrypoint /bin/bash icg-build-compare -lc \
  'sha256sum /build/.dfx/ic/canisters/indexer/indexer.wasm /build/.dfx/ic/canisters/indexer/indexer.wasm.gz /build/.dfx/ic/canisters/icg_ledger/icg_ledger.wasm'
```

Compare the 64-digit hashes with the corresponding `Module hash` fields. The Internet Computer publishes the hash of the currently installed Wasm module; see the [ICP reproducible-build guide](https://docs.internetcomputer.org/guides/canister-management/reproducible-builds/).

## Reproducibility limit

`Dockerfile.reproducible` uses Node 24.16.0, requests DFX 0.32.0, installs `ic-mops` 0.45.3, and copies `mops.lock`. It generates the ignored `dfx.json` from the tracked setup script and supplies the public canister IDs inside the build image. The build uses `linux/amd64` through the command above. The base image is **not pinned by digest**, apt package versions and the DFX installer script are not frozen, and this is not a recorded release-build provenance. Consequently, this setup alone does not guarantee byte-for-byte reproducibility across build dates. A successful hash match is meaningful; a mismatch cannot by itself establish that the published source differs from the deployed code.
