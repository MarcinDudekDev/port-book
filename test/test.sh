#!/usr/bin/env bash
# Test suite for port-book. Runs against a throwaway registry — never touches yours.
#
#   ./test/test.sh
#
# Each test asserts on real command output, not on exit codes alone.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PORT_BOOK="$HERE/../port-book"

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

export PORT_BOOK_REGISTRY="$TMPDIR_TEST/registry.json"
export PORT_BOOK_MIN=9000
export PORT_BOOK_MAX=9003

pass=0
fail=0

ok() { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass + 1)); }
no() { printf '  \033[31m✗\033[0m %s\n     expected: %s\n     actual:   %s\n' "$1" "$2" "$3"; fail=$((fail + 1)); }

eq() { # eq <description> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else no "$1" "$2" "$3"; fi
}

echo "port-book test suite"
echo

# --- assignment --------------------------------------------------------------
eq "get assigns the first port in range"        "9000" "$($PORT_BOOK get alpha)"
eq "get is idempotent for the same project"     "9000" "$($PORT_BOOK get alpha)"
eq "a second service gets a distinct port"      "9001" "$($PORT_BOOK get alpha worker)"
eq "a second project gets a distinct port"      "9002" "$($PORT_BOOK get beta)"

# --- check -------------------------------------------------------------------
eq "check reports a booked port" \
   "BOOKED: port 9000 -> alpha/main (since $(date +%Y-%m-%d))" \
   "$($PORT_BOOK check 9000)"
eq "check reports a free port"                  "AVAILABLE: port 9999 is free" "$($PORT_BOOK check 9999 || true)"

$PORT_BOOK check 9999 >/dev/null 2>&1
eq "check exits non-zero for a free port"       "1" "$?"

$PORT_BOOK check 9000 >/dev/null 2>&1
eq "check exits zero for a booked port"         "0" "$?"

# --- set ---------------------------------------------------------------------
eq "set registers an out-of-range port"         "3000" "$($PORT_BOOK set 3000 gamma web)"
eq "set moves a project+service off its old port" "4000" "$($PORT_BOOK set 4000 gamma web)"
eq "the old port is released by the move"       "AVAILABLE: port 3000 is free" "$($PORT_BOOK check 3000 || true)"

out=$($PORT_BOOK set 9000 delta 2>&1 || true)
eq "set refuses to steal another project's port" \
   "port-book: port 9000 is already booked by 'alpha'" "$out"

eq "set is idempotent for the owning project"   "9000" "$($PORT_BOOK set 9000 alpha main)"

# --- set: a move is a single registry write -------------------------------------
# The bug this guards against: `set` used to commit the delete of the old port
# and the booking of the new port as two separate writes. A kill between them
# left the project portless and the old number claimable by anyone.
$PORT_BOOK set 5000 atomic svc >/dev/null
$PORT_BOOK set 5001 atomic svc >/dev/null
eq "registry is valid JSON after a move"        "ok" "$(jq -e . "$PORT_BOOK_REGISTRY" >/dev/null 2>&1 && echo ok)"
eq "the move frees the old port"                "AVAILABLE: port 5000 is free" "$($PORT_BOOK check 5000 || true)"
eq "the move books the new port" \
   "BOOKED: port 5001 -> atomic/svc (since $(date +%Y-%m-%d))" \
   "$($PORT_BOOK check 5001)"
eq "a move leaves exactly one registry entry" \
   "1" "$(jq --arg p atomic --arg s svc \
        '[to_entries[] | select(.value.project == $p and .value.service == $s)] | length' \
        "$PORT_BOOK_REGISTRY")"
eq "no .tmp or .lock is left behind"            "ok" "$([[ ! -e "${PORT_BOOK_REGISTRY}.tmp" && ! -d "${PORT_BOOK_REGISTRY}.lock" ]] && echo ok)"

# --- free --------------------------------------------------------------------
eq "free releases and names the holder" \
   "Freed port 9002 (was: beta/main)" "$($PORT_BOOK free 9002)"
eq "free is graceful on an unbooked port"       "Port 9002 is not booked." "$($PORT_BOOK free 9002)"
eq "a freed port is handed out again"           "9002" "$($PORT_BOOK get epsilon)"

# --- validation --------------------------------------------------------------
out=$($PORT_BOOK check abc 2>&1 || true)
eq "non-numeric port is rejected"               "port-book: 'abc' is not a valid port (1-65535)" "$out"

out=$($PORT_BOOK set 70000 zeta 2>&1 || true)
eq "out-of-range port is rejected"              "port-book: '70000' is not a valid port (1-65535)" "$out"

out=$($PORT_BOOK get "" 2>&1 || true)
eq "empty project name is rejected"             "port-book: project name must not be empty" "$out"

# --- help and dash-prefixed names ---------------------------------------------
# The bug this guards against: `get --help` used to book a project literally
# named "--help". Help must print usage, exit 0, and never touch the registry.
reg_before=$(cat "$PORT_BOOK_REGISTRY")

out=$(PORT_BOOK_REGISTRY="$TMPDIR_TEST/help.json" $PORT_BOOK get --help); rc=$?
eq "get --help exits zero"                      "0" "$rc"
eq "get --help prints usage"                    "Usage: port-book <command> [args]" "${out%%$'\n'*}"
eq "get --help creates no registry file"        "ok" "$([[ ! -f "$TMPDIR_TEST/help.json" ]] && echo ok)"

out=$(PORT_BOOK_REGISTRY="$TMPDIR_TEST/h.json" $PORT_BOOK get -h); rc=$?
eq "get -h exits zero"                          "0" "$rc"
eq "get -h prints usage"                        "Usage: port-book <command> [args]" "${out%%$'\n'*}"
eq "get -h creates no registry file"            "ok" "$([[ ! -f "$TMPDIR_TEST/h.json" ]] && echo ok)"

out=$($PORT_BOOK get help); rc=$?
eq "get help prints usage"                      "Usage: port-book <command> [args]" "${out%%$'\n'*}"

out=$(PORT_BOOK_REGISTRY="$TMPDIR_TEST/sethelp.json" $PORT_BOOK set --help); rc=$?
eq "set --help exits zero"                      "0" "$rc"
eq "set --help prints usage"                    "Usage: port-book <command> [args]" "${out%%$'\n'*}"

out=$($PORT_BOOK get --nope 2>&1); rc=$?
eq "get --nope is rejected"                     "port-book: project name must not start with '-': '--nope'" "$out"
eq "get --nope exits non-zero"                  "2" "$rc"

out=$($PORT_BOOK get omega --svc 2>&1); rc=$?
eq "dash-prefixed service is rejected"          "port-book: service name must not start with '-': '--svc'" "$out"
eq "service rejection exits non-zero"           "2" "$rc"

eq "help and rejections never write the registry" "$reg_before" "$(cat "$PORT_BOOK_REGISTRY")"

# --- exhaustion --------------------------------------------------------------
$PORT_BOOK get proj-a >/dev/null   # 9003 — last free port in range
out=$($PORT_BOOK get proj-b 2>&1 | head -1 || true)
eq "exhausted range reports clearly"            "port-book: no available ports in range 9000-9003" "$out"

# --- registry integrity ------------------------------------------------------
eq "registry stays valid JSON"                  "ok" "$(jq -e . "$PORT_BOOK_REGISTRY" >/dev/null 2>&1 && echo ok)"
eq "no stale lock is left behind"               "ok" "$([[ ! -d "${PORT_BOOK_REGISTRY}.lock" ]] && echo ok)"

# --- concurrency -------------------------------------------------------------
# The bug this guards against: two simultaneous `get` calls reading the same
# registry state and both being handed the same port.
export PORT_BOOK_MIN=9500 PORT_BOOK_MAX=9599
for i in $(seq 1 12); do $PORT_BOOK get "race-$i" >/dev/null 2>&1 & done
wait
assigned=$(jq -r 'to_entries[] | select(.value.project | startswith("race-")) | .key' "$PORT_BOOK_REGISTRY" | sort -u | wc -l | tr -d ' ')
eq "12 concurrent gets yield 12 distinct ports" "12" "$assigned"

echo
echo "  $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
