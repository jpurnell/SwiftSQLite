#!/bin/bash
# Checks the public API against the promise in the DocC "Stability" article.
#
#   scripts/check-api.sh [BASELINE_TAG]    compare; exit 1 on a difference
#   scripts/check-api.sh --update          rewrite the inventory (a deliberate act: review the diff)
#
# Three checks. (1) `swift package diagnose-api-breaking-changes BASELINE_TAG`, which builds the baseline and reports any
# source-breaking change, minus the lines in project/api/breakage-allowlist.txt. (2) The sorted list of every public symbol,
# which must equal the committed inventory in project/api/, so an addition is a visible edit and a removal is a loud one.
# (3) No public declaration names a type from the system SQLite module (SQLite3, CSwiftSQLite), and no source file re-exports one
# with `@_exported`: the dependencies stay internal, so their versions do not leak into this package's contract.
# Each line of project/api/breakage-allowlist.txt is an approved break; a line starting with # is a comment saying why.
# Run it before tagging. A removal or changed signature needs a major version and a "### Breaking" heading under
# [Unreleased] in CHANGELOG.md.
set -euo pipefail
cd "$(dirname "$0")/.."

API_DIR="project/api"
ALLOWLIST="$API_DIR/breakage-allowlist.txt"
PRODUCTS=(SwiftSQLite SwiftSQLiteTesting)
FORBIDDEN_MODULES="SQLite3 CSwiftSQLite"
mode="compare"
baseline=""
if [ "${1:-}" = "--update" ]; then mode="update"; else baseline="${1:-}"; fi

mkdir -p "$API_DIR"
graph="$(mktemp -d)"
trap 'rm -r "$graph"' EXIT

swift package dump-symbol-graph --minimum-access-level public >/dev/null 2>&1
dir="$(find .build -type d -name symbolgraph -path '*out*' | head -1)"
[ -n "$dir" ] || { echo "no symbol graph was written" >&2; exit 2; }

inventory() {
  python3 -I - "$dir/$1.symbols.json" <<'PY'
import json, sys
graph = json.load(open(sys.argv[1]))
lines = set()
for s in graph["symbols"]:
    if s["accessLevel"] != "public":
        continue
    path = ".".join(s["pathComponents"])
    decl = "".join(f["spelling"] for f in s.get("declarationFragments", []))
    lines.add(f'{s["kind"]["identifier"].split(".", 1)[1]} {path} :: {decl}')
print("\n".join(sorted(lines)))
PY
}

# Prints the public symbols whose declaration refers to a type of a forbidden module (by the symbol graph's precise identifiers).
leaks() {
  python3 -I - "$dir/$1.symbols.json" $FORBIDDEN_MODULES <<'PY'
import json, sys
graph = json.load(open(sys.argv[1]))
modules = sys.argv[2:]
for s in graph["symbols"]:
    if s["accessLevel"] != "public":
        continue
    for f in s.get("declarationFragments", []):
        pid = f.get("preciseIdentifier", "")
        if any(f"{len(m)}{m}" in pid for m in modules):
            print(".".join(s["pathComponents"]), "refers to", pid)
PY
}

status=0
for product in "${PRODUCTS[@]}"; do
  file="$API_DIR/$product.api.txt"
  inventory "$product" > "$graph/$product.txt"
  if [ "$mode" = "update" ]; then
    cp "$graph/$product.txt" "$file"
    echo "wrote $file ($(wc -l < "$file" | tr -d ' ') symbols)"
  elif ! diff -u "$file" "$graph/$product.txt"; then
    echo "API inventory differs for $product: update it in the same commit (scripts/check-api.sh --update) and say why in the CHANGELOG." >&2
    status=1
  fi
  found="$(leaks "$product")"
  if [ -n "$found" ]; then
    echo "$product exposes a type from the system SQLite module:" >&2
    echo "$found" >&2
    status=1
  fi
done

if grep -rn --include='*.swift' "@_exported" Sources >/dev/null 2>&1; then
  echo "a source file re-exports a module with @_exported:" >&2
  grep -rn --include='*.swift' "@_exported" Sources >&2
  status=1
fi

if [ "$mode" = "compare" ] && [ -n "$baseline" ]; then
  args=(--baseline-dir "$graph/baseline")
  # The digester reads every line as an entry and has no comment syntax, so the comments that say why each entry is allowed
  # are removed before it sees the file.
  grep -v '^#' "$ALLOWLIST" | grep -v '^[[:space:]]*$' > "$graph/allowlist.txt" || true
  [ -s "$graph/allowlist.txt" ] && args+=(--breakage-allowlist-path "$graph/allowlist.txt")
  swift package diagnose-api-breaking-changes "$baseline" "${args[@]}" || status=1
fi
[ "$status" -eq 0 ] && echo "API check passed."
exit "$status"
