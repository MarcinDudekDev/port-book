#!/usr/bin/env bash
# Test suite for hooks/port_guard.py — asserts on both what it blocks and,
# just as importantly, what it stays quiet about.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$HERE/../hooks/port_guard.py"

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

export PORT_BOOK_REGISTRY="$TMPDIR_TEST/registry.json"
cat > "$PORT_BOOK_REGISTRY" <<'JSON'
{"8042": {"project": "booked-app", "service": "main", "booked": "2026-01-01"}}
JSON

pass=0
fail=0
ok() { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass + 1)); }
no() { printf '  \033[31m✗\033[0m %s\n     %s\n' "$1" "$2"; fail=$((fail + 1)); }

# fire <tool> <field> <text>  -> prints hook stdout
fire() {
    printf '{"tool_name":"%s","tool_input":{"%s":%s}}' "$1" "$2" "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$3")" \
        | python3 "$GUARD" 2>/dev/null
}

blocks() { # blocks <description> <tool> <field> <text>
    local out; out=$(fire "$2" "$3" "$4")
    if grep -q '"decision": *"block"' <<<"$out"; then ok "$1"; else no "$1" "expected a block, got: ${out:-<silence>}"; fi
}

quiet() { # quiet <description> <tool> <field> <text>
    local out; out=$(fire "$2" "$3" "$4")
    if [[ -z "$out" ]]; then ok "$1"; else no "$1" "expected silence, got: $out"; fi
}

echo "port_guard test suite"
echo
echo "  blocks unbooked ports in bind syntax:"
blocks "python .bind() tuple"        Write content 'sock.bind(("127.0.0.1", 8123))'
blocks "ThreadingHTTPServer tuple"   Write content 'with HTTPServer(("", 8124), H) as httpd:'
blocks "node .listen()"              Write content 'server.listen(8125)'
blocks "--port flag"                 Bash  command 'uvicorn app:app --port 8126'
blocks "--port= flag"                Bash  command 'python -m app --port=8127'
blocks "docker -p mapping"           Bash  command 'docker run -p 8128:8128 myimage'
blocks "PORT constant assignment"    Write content 'PORT = 8129'
blocks "localhost URL in config"     Write content 'upstream: http://localhost:8130'
blocks "0.0.0.0 bind address"        Write content 'bind = "0.0.0.0:8131"'
blocks "Edit new_string"             Edit  new_string 'app.listen(8132)'
blocks "python -m http.server"       Bash  command 'python -m http.server 8080'
blocks "python3 -m http.server"      Bash  command 'python3 -m http.server 8123'
blocks "Flask-style port= kwarg"     Write content 'app.run(port=8124)'
blocks "Go ListenAndServe"           Write content 'http.ListenAndServe(":8125", nil)'

echo
echo "  stays quiet when it should:"
quiet "a booked port"                Write content 'sock.bind(("127.0.0.1", 8042))'
quiet "prose containing numbers"     Write content 'We processed 8500 records in 9000 ms across 3000 files.'
quiet "a version string"             Write content 'VERSION = "8123"'
quiet "an external https URL"        Write content 'API = "https://api.example.com/v1"'
quiet "a port-book command itself"   Bash  command 'PORT=$(port-book get my-api) && echo "$PORT"'
quiet "editing the registry"         Write file_path '/home/u/.port-registry.json'
quiet "well-known port 443"          Write content 'server.listen(443)'
quiet "well-known port 5432"         Bash  command 'psql -h localhost -p 5432'
quiet "a bare integer in code"       Write content 'timeout = 8123'
quiet "http.server with a variable"  Bash  command 'python -m http.server "$PORT"'
quiet "http.server in prose"         Write content 'The http.server module returned 404 errors.'
quiet "http.server in a comment"     Write content '# see http.server for a quick static server. In production we had 9500 users.'
quiet "man http.server pipeline"     Bash  command 'man http.server | grep 8000'
quiet "empty input"                  Bash  command ''

echo
echo "  performance (no ReDoS):"
# The old flag-eating pattern backtracked exponentially on runs of dashed
# tokens — 24 of them took 16s through the real hook. A PreToolUse hook must
# not hang, so this fires the worst case found: `python -m http.server` +
# 30 dashed tokens + a trailing word, no port. Block or silence both pass;
# only taking longer than 1s fails.
redos_cmd="python -m http.server"
for _ in $(seq 30); do redos_cmd="$redos_cmd --aaaa"; done
redos_cmd="$redos_cmd done"
payload=$(printf '{"tool_name":"Bash","tool_input":{"command":%s}}' \
    "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$redos_cmd")")
if python3 - "$GUARD" "$payload" <<'PY'
import subprocess, sys
try:
    subprocess.run([sys.executable, sys.argv[1]], input=sys.argv[2],
                   capture_output=True, text=True, timeout=1)
except subprocess.TimeoutExpired:
    sys.exit(1)
PY
then ok "30 dashed tokens after http.server return in <1s"
else no "30 dashed tokens after http.server return in <1s" "hook exceeded the 1s timeout"
fi

echo
echo "  advisory mode:"
out=$(PORT_GUARD_WARN=1 fire Write content 'server.listen(8140)')
if [[ -z "$out" ]]; then ok "PORT_GUARD_WARN=1 never blocks"; else no "PORT_GUARD_WARN=1 never blocks" "got: $out"; fi

echo
echo "  $pass passed, $fail failed"
[[ "$fail" -eq 0 ]]
