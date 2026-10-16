#!/bin/bash

# DOS Protection Validation Script
# Verifies that ALL query methods are protected against --update forced calls
# in inspect_message functions.

set -e

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
INDEXER_FILE="$PROJECT_DIR/src/backend/src/Indexer.mo"
TOKEN_FILE="$PROJECT_DIR/src/backend/src/Token.mo"

echo "╔════════════════════════════════════════════════════════════╗"
echo "║      Query Method DOS Protection Validation                ║"
echo "╚════════════════════════════════════════════════════════════╝"
echo ""

# Extract query methods from Motoko source
extract_query_methods() {
  local file=$1
  local canister_name=$(basename "$file" .mo)

  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "📋 $canister_name - Query Methods Detection"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  # Find all "public shared query func" or "public query func" declarations
  # Matches: `public query func`, `public shared query func`, `public query ({ caller }) func`,
  #          `public shared query ({ caller })func`
  local query_methods=$(grep -E "^\s*public\s+(shared\s+)?query\s*(\(\{[^}]*\}\))?\s*func\s+[A-Za-z_][A-Za-z0-9_]*" "$file" | \
    sed -E 's/.*func\s+([A-Za-z_][A-Za-z0-9_]*).*/\1/' | \
    sort | uniq)

  echo "Found query methods:"
  if [ -z "$query_methods" ]; then
    echo "  ❌ No query methods found"
    echo ""
    return 1
  fi

  local count=0
  while IFS= read -r method; do
    echo "  ✓ $method"
    ((count++))
  done <<< "$query_methods"

  echo ""
  echo "Total: $count query methods"
  echo ""

  # Now check inspect_message protection
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "🔐 Checking inspect_message Protection"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  # Find is_query_method function
  if ! grep -q "is_query_method" "$file"; then
    echo "  ❌ ERROR: is_query_method() function not found!"
    echo "     This canister is VULNERABLE to DOS attacks!"
    return 2
  fi

  echo "  ✓ is_query_method() helper function found"

  # Extract methods listed in is_query_method switch
  local protected=$(sed -n '/private func is_query_method/,/^  };/p' "$file" | \
    grep -oE "case \(#[a-z_][a-zA-Z0-9_]*" | \
    sed 's/case (#//' | \
    sort | uniq)

  echo ""
  echo "Protected query methods in is_query_method():"
  local protected_count=0
  while IFS= read -r method; do
    echo "  ✓ $method"
    ((protected_count++))
  done <<< "$protected"

  echo ""

  # Find unprotected methods
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "⚠️  Checking for Unprotected Query Methods"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  local unprotected_found=0
  while IFS= read -r method; do
    if ! echo "$protected" | grep -q "^${method}$"; then
      echo "  ❌ UNPROTECTED: $method"
      unprotected_found=1
    fi
  done <<< "$query_methods"

  if [ $unprotected_found -eq 0 ]; then
    echo "  ✅ All query methods are protected!"
  fi

  echo ""

  # Summary
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "📊 Summary for $canister_name"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "  Total query methods: $count"
  echo "  Protected methods:   $protected_count"

  if [ "$count" -eq "$protected_count" ]; then
    echo "  Status: ✅ SECURE - All query methods protected"
  else
    local unprotected=$((count - protected_count))
    echo "  Status: ❌ VULNERABLE - $unprotected unprotected method(s)"
    return 3
  fi

  echo ""
}

# Inter-canister calls skip inspect_message and run as paid replicated calls,
# so every Indexer query must reject canister callers itself.
check_query_guards() {
  local file=$1

  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo "🛡️  Indexer - Inter-canister Query Guards"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  # For each query, look for guard_query(caller) or assert_owner(caller)
  # before the next public declaration
  local unguarded=$(awk '
    /public[[:space:]]+(shared[[:space:]]+)?query/ {
      if (name != "" && !guarded) print name
      match($0, /func[[:space:]]+[A-Za-z_][A-Za-z0-9_]*/)
      name = substr($0, RSTART + 5, RLENGTH - 5); gsub(/^[[:space:]]+/, "", name)
      guarded = 0; next
    }
    /public[[:space:]]+shared|public[[:space:]]+func|system[[:space:]]+func/ {
      if (name != "" && !guarded) print name
      name = ""
    }
    /guard_query\(caller\)|assert_owner\(caller\)/ { guarded = 1 }
    END { if (name != "" && !guarded) print name }
  ' "$file")

  if [ -z "$unguarded" ]; then
    echo "  ✅ All query methods reject inter-canister callers"
    echo ""
    return 0
  fi

  while IFS= read -r method; do
    echo "  ❌ NO CALLER GUARD: $method"
  done <<< "$unguarded"
  echo ""
  return 4
}

# Main execution
INDEXER_STATUS=0
TOKEN_STATUS=0

extract_query_methods "$INDEXER_FILE" || INDEXER_STATUS=$?
check_query_guards "$INDEXER_FILE" || INDEXER_STATUS=$?
extract_query_methods "$TOKEN_FILE" || TOKEN_STATUS=$?

echo "╔════════════════════════════════════════════════════════════╗"
echo "║                      Final Report                          ║"
echo "╚════════════════════════════════════════════════════════════╝"

if [ $INDEXER_STATUS -eq 0 ] && [ $TOKEN_STATUS -eq 0 ]; then
  echo "✅ Both canisters are SECURE against query DOS attacks"
  exit 0
else
  echo "❌ One or more canisters have VULNERABILITIES"
  if [ $INDEXER_STATUS -ne 0 ]; then
    echo "  - Indexer.mo: VULNERABLE"
  fi
  if [ $TOKEN_STATUS -ne 0 ]; then
    echo "  - Token.mo: VULNERABLE"
  fi
  exit 1
fi
