#!/usr/bin/env bash
# Run a js-ceramic v6 node on top of a running ceramic-one.
#
#   yarn ceramic:bridge
#
# OrbisDB (via @useorbis/db-sdk) creates models and follows the indexing feed
# through the js-ceramic /api/v0 API, which ceramic-one doesn't serve. js-ceramic
# v6 stores its events in ceramic-one (Recon mode), so pointing
# orbisdb-settings.json's ceramic.node at this bridge makes both work again.
# Stopgap until web3.db talks to ceramic-one directly through @ceramic-sdk.
#
# Env (defaults in brackets):
#   CERAMIC_ONE_URL  ceramic-one RPC [http://127.0.0.1:5101]
#   CERAMIC_NETWORK  must match ceramic-one's --network [inmemory]
#   BRIDGE_PORT      js-ceramic API port [7007]
#   BRIDGE_DIR       config, state store and index [<repo>/.ceramic-bridge]
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
ceramic_one="${CERAMIC_ONE_URL:-http://127.0.0.1:5101}"
network="${CERAMIC_NETWORK:-inmemory}"
port="${BRIDGE_PORT:-7007}"
dir="${BRIDGE_DIR:-$root/.ceramic-bridge}"

if ! curl -sf -m 3 "$ceramic_one/ceramic/liveness" >/dev/null; then
  echo "ceramic-one isn't reachable at $ceramic_one. Start it first:" >&2
  echo "  ceramic-one daemon --network $network" >&2
  exit 1
fi
# @ceramicnetwork/cli is a dependency of this repo; fall back to a global install.
ceramic_bin="$root/node_modules/.bin/ceramic"
[ -x "$ceramic_bin" ] || ceramic_bin="$(command -v ceramic || true)"
if [ -z "$ceramic_bin" ]; then
  echo "js-ceramic CLI not found: run yarn install here (or npm i -g @ceramicnetwork/cli@6)" >&2
  exit 1
fi

# An inmemory ceramic-one starts empty, so state from its last run (stream
# state, feed position) would be stale: start clean.
if [ "$network" = "inmemory" ]; then rm -rf "$dir/statestore" "$dir/indexing.sqlite"; fi
mkdir -p "$dir/statestore"
cat >"$dir/daemon.config.json" <<EOF
{
  "anchor": {},
  "http-api": { "cors-allowed-origins": [".*"], "admin-dids": [] },
  "ipfs": { "mode": "remote", "host": "$ceramic_one" },
  "logger": { "log-level": 2, "log-to-files": false },
  "metrics": { "metrics-exporter-enabled": false },
  "network": { "name": "$network" },
  "node": {},
  "state-store": { "mode": "fs", "local-directory": "$dir/statestore" },
  "indexing": {
    "db": "sqlite://$dir/indexing.sqlite",
    "allow-queries-before-historical-sync": true,
    "disable-composedb": false,
    "enable-historical-sync": false
  }
}
EOF

echo "js-ceramic bridge on :$port -> ceramic-one $ceramic_one (network: $network)"
CERAMIC_RECON_MODE=true exec "$ceramic_bin" daemon --config "$dir/daemon.config.json" --port "$port"
