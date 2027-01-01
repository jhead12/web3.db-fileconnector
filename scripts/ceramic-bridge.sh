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
#   BRIDGE_HOST      address the API listens on [127.0.0.1]. The API has no
#                    login for reads or writes: keep it on this computer.
#   BRIDGE_ORIGINS   regex of the web pages allowed to call the API from a browser
#                    [this computer's web3.db (7008) and client dev server (3001)]
#   BRIDGE_DIR       config, state store and index [<repo>/.ceramic-bridge]
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
ceramic_one="${CERAMIC_ONE_URL:-http://127.0.0.1:5101}"
network="${CERAMIC_NETWORK:-inmemory}"
port="${BRIDGE_PORT:-7007}"
host="${BRIDGE_HOST:-127.0.0.1}"
default_origins='^http://(localhost|127[.]0[.]0[.]1):(3001|7008)$'
origins="${BRIDGE_ORIGINS:-$default_origins}"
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

# Keep the state store and index between runs: ceramic-one keeps its events on
# disk, even on the inmemory network (which only means "no public peers").
# To reset, stop the stack and delete both together with ceramic-one's store.
mkdir -p "$dir/statestore"
# Admin DIDs allowed to change what this node indexes, one per line, in a file
# that stays on this machine. None by default.
admins=""
if [ -s "$dir/admin-dids" ]; then
  admins="$(grep '^did:key:z' "$dir/admin-dids" | sed 's/.*/"&"/' | paste -sd, -)"
fi
cat >"$dir/daemon.config.json" <<EOF
{
  "anchor": {},
  "http-api": { "hostname": "$host", "cors-allowed-origins": ["$origins"], "admin-dids": [$admins] },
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

echo "js-ceramic bridge on $host:$port -> ceramic-one $ceramic_one (network: $network)"
CERAMIC_RECON_MODE=true exec "$ceramic_bin" daemon --config "$dir/daemon.config.json" --port "$port"
