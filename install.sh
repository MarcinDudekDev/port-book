#!/usr/bin/env bash
# Installs port-book into ~/.local/bin (override with PREFIX=...).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
BINDIR="$PREFIX/bin"

command -v jq >/dev/null 2>&1 || {
    echo "port-book needs jq. Install it first:" >&2
    echo "  macOS:  brew install jq" >&2
    echo "  Debian: sudo apt install jq" >&2
    exit 1
}

mkdir -p "$BINDIR"
install -m 755 "$HERE/port-book" "$BINDIR/port-book"
echo "Installed: $BINDIR/port-book"

case ":$PATH:" in
    *":$BINDIR:"*) ;;
    *) echo
       echo "NOTE: $BINDIR is not on your PATH. Add this to your shell profile:"
       echo "  export PATH=\"\$PATH:$BINDIR\""
       ;;
esac

echo
echo "Try it:  port-book get my-first-project"
echo
echo "For coding agents, see the README — the skill in skills/ tells an agent to use"
echo "this, and the hook in hooks/ is what actually makes it do so."
