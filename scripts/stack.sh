#!/usr/bin/env bash
# The local web3.db stack in one command: IPFS -> ceramic-one -> js-ceramic
# bridge -> web3.db server, then the app's Ceramic models.
#
#   yarn stack:up [--models <dir>]... [--env <file> [--env-prefix VITE_CERAMIC_]]
#   yarn stack:status
#   yarn stack:down
#
# up reuses anything already healthy, starts the rest detached (logs and pids
# in .stack/), waits for each health check, points orbisdb-settings.json at the
# bridge, and runs models:deploy for every --models folder. With --env, model
# ids are written to that env file as <prefix><MODEL_NAME>_MODEL=<id>.
# down stops only what this script started (plus the bridge and this repo's
# web3.db server); an IPFS or ceramic-one you started yourself keeps running.
#
# Env: IPFS_BIN, CERAMIC_ONE_BIN, CERAMIC_NETWORK [inmemory], PORT [7008].
# ceramic-one's peer port (4101) listens on this computer only. IPFS takes its
# peer addresses from its own config (Addresses.Swarm).
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
state="$root/.stack"
network="${CERAMIC_NETWORK:-inmemory}"
port="${PORT:-7008}"
mkdir -p "$state"

first_bin() { for b in "$@"; do [ -n "$b" ] && command -v "$b" >/dev/null 2>&1 && { command -v "$b"; return; }; done; return 1; }
# Homebrew's Kubo first: an old ~/.local/bin/ipfs can have a repo version mismatch.
ipfs_bin="$(first_bin "${IPFS_BIN:-}" /opt/homebrew/bin/ipfs ipfs || true)"
ceramic_one_bin="$(first_bin "${CERAMIC_ONE_BIN:-}" /opt/homebrew/bin/ceramic-one ceramic-one || true)"

healthy() {
  case "$1" in
    ipfs) curl -sf -m 2 -X POST http://127.0.0.1:5001/api/v0/version >/dev/null ;;
    ceramic-one) curl -sf -m 2 http://127.0.0.1:5101/ceramic/liveness >/dev/null ;;
    bridge) curl -s -m 2 http://127.0.0.1:7007/api/v0/node/healthcheck | grep -qi alive ;;
    web3db) curl -s -m 2 "http://localhost:$port/api/healthcheck" | grep -q OK ;;
  esac
}

start() { # name, command...
  local name="$1"; shift
  nohup "$@" >"$state/$name.log" 2>&1 &
  echo $! >"$state/$name.pid"
  disown
}

wait_healthy() { # name, seconds
  local name="$1" pid
  pid="$(cat "$state/$name.pid" 2>/dev/null || true)"
  for _ in $(seq 1 "$2"); do
    healthy "$name" && { echo "  $name: up"; return 0; }
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      echo "  $name: exited during startup; last log lines ($state/$name.log):" >&2
      tail -15 "$state/$name.log" >&2
      exit 1
    fi
    sleep 1
  done
  echo "  $name: not healthy after $2s (see $state/$name.log)" >&2
  exit 1
}

bridge_pids() { pgrep -f "ceramic daemon --config $root/.ceramic-bridge" || true; }
web3db_pid() { # the listener on $port, if it runs from this repo
  local pid
  pid="$(lsof -ti "tcp:$port" -sTCP:LISTEN 2>/dev/null | head -1 || true)"
  [ -n "$pid" ] && [ "$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')" = "$root" ] && echo "$pid"
  return 0
}

stop_pid() { # name, pid
  [ -n "$2" ] && kill "$2" 2>/dev/null && echo "  $1: stopped ($2)"
  rm -f "$state/$1.pid"
}

status() {
  for s in ipfs ceramic-one bridge web3db; do
    if healthy "$s"; then echo "  $s: up"; else echo "  $s: down"; fi
  done
}

up() {
  local models=() env_file="" env_prefix="VITE_CERAMIC_"
  while [ $# -gt 0 ]; do
    case "$1" in
      --models) models+=("$2"); shift 2 ;;
      --env) env_file="$2"; shift 2 ;;
      --env-prefix) env_prefix="$2"; shift 2 ;;
      *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
  done

  echo "Starting the web3.db stack (Ceramic network: $network)"
  if healthy ipfs; then echo "  ipfs: already up"; else
    [ -n "$ipfs_bin" ] || { echo "IPFS (Kubo) not found: brew install kubo, or set IPFS_BIN" >&2; exit 1; }
    start ipfs "$ipfs_bin" daemon
    wait_healthy ipfs 60
  fi

  local fresh_ceramic=0
  if healthy ceramic-one; then echo "  ceramic-one: already up"; else
    [ -n "$ceramic_one_bin" ] || { echo "ceramic-one not found: brew install ceramicnetwork/tap/ceramic-one, or set CERAMIC_ONE_BIN" >&2; exit 1; }
    start ceramic-one "$ceramic_one_bin" daemon --network "$network" \
      --swarm-addresses /ip4/127.0.0.1/tcp/4101 --swarm-addresses /ip4/127.0.0.1/udp/4101/quic-v1
    wait_healthy ceramic-one 60
    fresh_ceramic=1
  fi

  # A bridge left over from an earlier ceramic-one has a dead feed: restart it.
  if [ "$fresh_ceramic" = 1 ] && [ -n "$(bridge_pids)" ]; then
    for pid in $(bridge_pids); do stop_pid bridge "$pid"; done
    sleep 2
  fi
  if healthy bridge; then echo "  bridge: already up"; else
    start bridge env CERAMIC_NETWORK="$network" bash "$root/scripts/ceramic-bridge.sh"
    wait_healthy bridge 90
  fi

  # OrbisDB must talk to the bridge, not ceramic-one (see scripts/ceramic-bridge.sh).
  local settings="$root/orbisdb-settings.json" restart_web3db=0
  if [ -f "$settings" ]; then
    local changed
    changed="$(node -e '
      const fs = require("fs"); const f = process.argv[1]; const s = JSON.parse(fs.readFileSync(f, "utf8"));
      const c = s.configuration?.ceramic; if (!c) { console.log("noconfig"); process.exit(0); }
      if (c.node === "http://localhost:7007" || c.node === "http://localhost:7007/") { console.log("ok"); process.exit(0); }
      if (!fs.existsSync(f + ".pre-bridge.bak")) fs.copyFileSync(f, f + ".pre-bridge.bak");
      c.node = "http://localhost:7007"; fs.writeFileSync(f, JSON.stringify(s, null, 2) + "\n"); console.log("changed");
    ' "$settings")"
    case "$changed" in
      changed) echo "  orbisdb-settings.json: ceramic.node -> http://localhost:7007 (backup: .pre-bridge.bak)"; restart_web3db=1 ;;
      noconfig) echo "orbisdb-settings.json has no configuration yet: open the web3.db setup first" >&2; exit 1 ;;
    esac
  else
    echo "No orbisdb-settings.json yet: run the web3.db setup first (README)" >&2; exit 1
  fi

  if [ "$restart_web3db" = 1 ]; then stop_pid web3db "$(web3db_pid)"; sleep 2; fi
  if healthy web3db; then echo "  web3db: already up"; else
    (cd "$root" && start web3db env PORT="$port" node index.js)
    wait_healthy web3db 90
  fi

  for dir in "${models[@]+"${models[@]}"}"; do
    echo "Deploying models from $dir"
    node "$root/scripts/deploy-models.mjs" "$dir" ${env_file:+--env="$env_file" --env-prefix="$env_prefix"}
  done
  echo "Stack is up. Logs: $state/"
}

down() {
  echo "Stopping the web3.db stack"
  stop_pid web3db "$(web3db_pid)"
  for pid in $(bridge_pids); do stop_pid bridge "$pid"; done
  for s in ceramic-one ipfs; do
    if [ -f "$state/$s.pid" ]; then stop_pid "$s" "$(cat "$state/$s.pid")"; else echo "  $s: not started by stack:up, left running"; fi
  done
}

cmd="${1:-up}"; shift || true
case "$cmd" in
  up) up "$@" ;;
  down) down ;;
  status) status ;;
  *) echo "Usage: stack.sh up|down|status" >&2; exit 1 ;;
esac
