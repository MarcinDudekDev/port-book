#!/usr/bin/env python3
"""PreToolUse hook: stop an agent from hardcoding a port it never booked.

Fires on Bash / Write / Edit calls that contain *bind syntax* — the small set of
forms that actually commit to a port number. It deliberately does NOT match bare
integers, so documentation, URLs, config values, timeouts and log lines stay quiet.

Install (Claude Code), in ~/.claude/settings.json:

    {
      "hooks": {
        "PreToolUse": [
          {
            "matcher": "Bash|Write|Edit",
            "hooks": [
              {"type": "command", "command": "/absolute/path/to/port_guard.py"}
            ]
          }
        ]
      }
    }

Behaviour: a port found in bind syntax is allowed if it is booked in the registry,
and blocked with an actionable message if it is not. Set PORT_GUARD_WARN=1 to make
it advisory (never blocks) while you see how noisy it is on your own workflow.
"""

import json
import os
import re
import subprocess
import sys

REGISTRY = os.environ.get(
    "PORT_BOOK_REGISTRY", os.path.expanduser("~/.port-registry.json")
)
WARN_ONLY = os.environ.get("PORT_GUARD_WARN") == "1"

# Ports that are conventionally not project-specific and would only create noise.
IGNORED = {80, 443, 22, 3306, 5432, 6379, 27017, 25, 587, 993, 0}

# Bind syntax only. Each pattern captures the port in group 1.
BIND_PATTERNS = [
    r"\.bind\(\(\s*[^,]+,\s*(\d{2,5})\s*\)\)",        # sock.bind(("127.0.0.1", 8000))
    r"\.listen\(\s*(\d{2,5})",                         # server.listen(8000)
    r"HTTPServer\(\(\s*[^,]+,\s*(\d{2,5})\s*\)",       # HTTPServer(("", 8000), H)
    r"--port[=\s]+(\d{2,5})",                          # --port 8000 / --port=8000
    r"-p\s+(\d{2,5}):\d{2,5}",                         # docker -p 8000:8000
    r"\bPORT\s*[:=]\s*[\"']?(\d{2,5})",                # PORT = 8000 / PORT: 8000
    r"localhost:(\d{2,5})",                            # bound-to URLs in configs
    r"127\.0\.0\.1:(\d{2,5})",
    r"0\.0\.0\.0:(\d{2,5})",
    # python -m http.server 8000 — anchored on the module invocation so prose
    # mentioning http.server stays quiet. Deliberately linear: no flag-eating,
    # because a run of dashed tokens made the old pattern backtrack
    # exponentially and hang the hook. The cost is that flags between the
    # module and the port (e.g. --bind 127.0.0.1) are missed — accepted.
    r"\bpython3?\s+-m\s+http\.server\s+(\d{2,5})\b",
    r"\bport\s*=\s*(\d{2,5})\b",                       # app.run(port=8000)
    r"ListenAndServe\(\s*\"[^\"]*:(\d{2,5})",          # http.ListenAndServe(":8000", nil)
]

# Anything that is clearly consulting or updating the registry is exempt, or the
# guard would block the very command it is telling you to run.
EXEMPT = re.compile(r"port-book|port-registry\.json|port_guard")


def booked_ports():
    try:
        with open(REGISTRY) as fh:
            return {int(p) for p in json.load(fh)}
    except (OSError, ValueError):
        return set()


def find_unbooked(text):
    booked = booked_ports()
    hits = []
    for pattern in BIND_PATTERNS:
        for match in re.finditer(pattern, text):
            port = int(match.group(1))
            if port in IGNORED or port in booked or not 1 <= port <= 65535:
                continue
            hits.append((port, match.group(0).strip()))
    # De-duplicate by port, keep first occurrence.
    seen, unique = set(), []
    for port, snippet in hits:
        if port not in seen:
            seen.add(port)
            unique.append((port, snippet))
    return unique


def registry_owner_hint():
    try:
        out = subprocess.run(
            ["port-book", "list"], capture_output=True, text=True, timeout=5
        )
        return out.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def main():
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        sys.exit(0)  # Malformed input is not this hook's problem — never block on it.

    tool_input = payload.get("tool_input", {})
    text = " ".join(
        str(tool_input.get(key, ""))
        for key in ("command", "content", "new_string", "file_path")
    )
    if not text.strip() or EXEMPT.search(text):
        sys.exit(0)

    unbooked = find_unbooked(text)
    if not unbooked:
        sys.exit(0)

    ports = ", ".join(str(p) for p, _ in unbooked)
    example = unbooked[0][1]
    reason = (
        f"Port {ports} is not booked (found in: {example}).\n"
        f"Book it first, then use the number it gives you:\n"
        f"  port-book get <project> [service]     # assigns one, prints it\n"
        f"  port-book set {unbooked[0][0]} <project> [service]   # if this port is fixed\n"
        f"Check the ledger with `port-book list`."
    )

    if WARN_ONLY:
        print(f"port-guard (advisory): {reason}", file=sys.stderr)
        sys.exit(0)

    print(json.dumps({"decision": "block", "reason": reason}))
    sys.exit(0)


if __name__ == "__main__":
    main()
