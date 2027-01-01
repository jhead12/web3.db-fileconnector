#!/usr/bin/env bash
# Share the local web3.db stack with your own devices over Tailscale.
# The services stay bound to 127.0.0.1; `tailscale serve` forwards to them from
# the tailnet only (not the public internet).
#
#   yarn tailnet:up [--db]   web3.db over HTTPS; --db also forwards Postgres
#   yarn tailnet:status
#   yarn tailnet:down
#
# Needs Tailscale installed and signed in. Env: PORT [7008], PG_PORT [5432].
# IPFS (5001) and ceramic-one (5101) are admin APIs and are deliberately not shared.
set -euo pipefail

port="${PORT:-7008}"
pg_port="${PG_PORT:-5432}"

ts="$(command -v tailscale || true)"
[ -n "$ts" ] || ts=/Applications/Tailscale.app/Contents/MacOS/Tailscale
[ -x "$ts" ] || { echo "Tailscale isn't installed: https://tailscale.com/download" >&2; exit 1; }

case "${1:-}" in
  up)
    "$ts" serve --bg --https=443 "http://127.0.0.1:$port"
    if [ "${2:-}" = "--db" ]; then
      "$ts" serve --bg --tcp="$pg_port" "tcp://127.0.0.1:$pg_port"
    fi
    "$ts" serve status
    ;;
  status) "$ts" serve status ;;
  down)
    # Turn off only what this script adds, not the whole serve config.
    "$ts" serve --https=443 off || true
    "$ts" serve --tcp="$pg_port" off 2>/dev/null || true
    ;;
  *) echo "usage: $0 up [--db] | status | down" >&2; exit 2 ;;
esac
