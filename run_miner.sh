#!/usr/bin/env bash
# Usage: DUCO_USER=name ./run_miner.sh [port ...] [client options]
# Or put DUCO_USER=... and DUCO_KEY=... (mining key, if set) in duco.conf (git-ignored).
set -euo pipefail
cd "$(dirname "$0")"
if [ -f duco.conf ]; then set -a; . ./duco.conf; set +a; fi
: "${DUCO_USER:?set DUCO_USER or create duco.conf}"
PORTS=()
while [ $# -gt 0 ] && [[ "$1" != -* ]]; do PORTS+=("$1"); shift; done
[ ${#PORTS[@]} -gt 0 ] || PORTS=("${MINER_PORT:-/dev/ttyUSB1}")
exec python3 host/duco_miner.py "${PORTS[@]}" --user "$DUCO_USER" "$@"
