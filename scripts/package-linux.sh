#!/bin/bash
# Makes the Linux download: the program, and what AI agents need to connect to it, in the same places as in this repository.
#   scripts/package-linux.sh <version> <program> <folder to put it in>
set -euo pipefail
[ $# = 3 ] || { echo "Usage: package-linux.sh <version> <program> <folder>" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; NAME="theguard-$1-linux-x64"
mkdir -p "$3"; STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT; D="$STAGE/$NAME"

# Named one by one, so tests and leftovers never get in. The updater reads $NAME/theguard, so that path can't change.
install -Dm755 "$2" "$D/theguard"
install -Dm644 "$ROOT/portable/DOWNLOAD.md" "$D/README.md"
for f in LICENSE scripts/connect-agents.py integrations/{health.py,budgets.py,otel.py,setup_sessions.py,pyproject.toml,amplifier_module_hooks_theguard/__init__.py}; do
  install -Dm644 "$ROOT/$f" "$D/$f"
done
chmod -R u=rwX,go=rX "$D"
tar -C "$STAGE" --owner=0 --group=0 -czf "$3/$NAME.tar.gz" "$NAME"
echo "$3/$NAME.tar.gz"
