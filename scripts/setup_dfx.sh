#!/usr/bin/env bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"

if [[ -e dfx.json ]]; then
    echo "dfx.json already exists; leaving it unchanged."
    exit 0
fi

cat > dfx.json <<'JSON'
{
  "version": 1,
  "canisters": {
    "icg_ledger": {
      "type": "motoko",
      "main": "src/backend/src/Token.mo",
      "args": "-v --incremental-gc",
      "candid": "canisters/icg_ledger.did"
    },
    "indexer": {
      "type": "motoko",
      "main": "src/backend/src/Indexer.mo",
      "args": "-v --incremental-gc",
      "gzip": true
    }
  },
  "defaults": {
    "build": {
      "packtool": "mops sources",
      "args": ""
    },
    "replica": {
      "subnet_type": "system"
    }
  }
}
JSON

echo "Created local dfx.json (ignored by Git)."
