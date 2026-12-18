#!/usr/bin/env bash
# Run a ZorkAI pull request's backend locally so the AdventureBreaker harness can play it.
#
#   tools/zorkai-pr.sh up   <PR> <game> [--base] [--merge] [--no-ai]   # worktree + build + start (+ main baseline)
#   tools/zorkai-pr.sh down <PR>                             # stop servers, remove worktrees
#   tools/zorkai-pr.sh status
#
# game: zork | planetfall | stationfall
#
# The backend runs in ZorkAI's self-hosted mode (ZORKAI_SELF_HOSTED=true): file-backed sessions and
# saves, no AWS. The AI endpoint is taken from the caller's environment, unchanged:
#   OPEN_AI_KEY                     -> the real OpenAI API (prod parity; preferred)
#   OPENAI_BASE_URL / ZORKAI_PROVIDER [+ OPENAI_MODEL] -> any OpenAI-compatible server (Ollama etc.)
# With neither, the backend refuses to boot. --no-ai boots it against a dead local endpoint instead:
# only engine-native commands then work (movement, look, wait, spine opening...); anything that
# needs the AI parser comes back empty and logs AI_FAILURE.
#
# Ports: PR backend = game's local port (zork 5100, planetfall 5101, stationfall 5103, matching
# ZorkAI's compose.yaml and adventurebreaker/config.py); --base starts origin/main at port+100.
#
# Env: ZORKAI_DIR   ZorkAI checkout to fetch into (default: ../ZorkAI next to this repo; cloned if absent)
#      PR_WORK_DIR  where worktrees, logs and save data go (default: $ZORKAI_DIR/../zorkai-pr)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZORKAI_DIR="${ZORKAI_DIR:-$(cd "$here/.." && pwd)/ZorkAI}"
PR_WORK_DIR="${PR_WORK_DIR:-$(dirname "$ZORKAI_DIR")/zorkai-pr}"

die() { echo "zorkai-pr: $*" >&2; exit 1; }

project_for() {
  case "$1" in
    zork)        echo "Lambda/src/Lambda" ;;
    planetfall)  echo "Planetfall-Lambda/src/Planetfall-Lambda" ;;
    stationfall) echo "Stationfall-Lambda/src/Stationfall-Lambda" ;;
    *) die "unknown game '$1' (zork|planetfall|stationfall)" ;;
  esac
}
port_for()     { case "$1" in zork) echo 5100;; planetfall) echo 5101;; stationfall) echo 5103;; esac; }
endpoint_for() { case "$1" in zork) echo ZorkOne;; planetfall) echo Planetfall;; stationfall) echo Stationfall;; esac; }

ensure_repo() {
  if ! git -C "$ZORKAI_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    echo "== cloning ZorkAI into $ZORKAI_DIR"
    GIT_LFS_SKIP_SMUDGE=1 git clone --depth 200 https://github.com/arsindelve/zorkai "$ZORKAI_DIR"
  fi
  command -v dotnet >/dev/null || die "dotnet SDK not found (need .NET 10; on Ubuntu: apt-get install -y dotnet-sdk-10.0)"
}

# start <label> <worktree> <game> <port>
start() {
  local label="$1" wt="$2" game="$3" port="$4" proj log data
  proj="$(project_for "$game")"
  log="$PR_WORK_DIR/$label.log"; data="$PR_WORK_DIR/$label-data"
  mkdir -p "$data"
  if curl -s -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null; then
    die "port $port already in use (run '$0 status' / '$0 down <PR>', or stop the other server)"
  fi
  echo "== building $label ($proj)"
  dotnet build "$wt/$proj" -c Release --nologo -v q >"$log.build" 2>&1 || { tail -30 "$log.build"; die "build failed for $label"; }
  echo "== starting $label on :$port"
  ( cd "$wt" && ZORKAI_SELF_HOSTED=true ZORKAI_SAVE_DIR="$data" \
      ASPNETCORE_URLS="http://127.0.0.1:$port" ASPNETCORE_ENVIRONMENT=Production \
      nohup dotnet run --no-build -c Release --project "$proj" >"$log" 2>&1 & echo $! >"$PR_WORK_DIR/$label.pid" )
  local pid; pid="$(cat "$PR_WORK_DIR/$label.pid")"
  for _ in $(seq 1 60); do
    kill -0 "$pid" 2>/dev/null || { tail -30 "$log"; die "$label exited during startup (log $log)"; }
    curl -s -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null && { echo "   up: http://127.0.0.1:$port/$(endpoint_for "$game")  (log $log)"; return 0; }
    sleep 2
  done
  tail -30 "$log"; die "$label did not come up on :$port"
}

ai_note() {
  if [ "${OPENAI_BASE_URL:-}" = "http://127.0.0.1:9/v1" ]; then
    echo "AI: NONE (--no-ai) — only engine-native commands work; AI-parsed commands come back empty (AI_FAILURE in the log)"
  elif [ -n "${OPENAI_BASE_URL:-}" ] || { [ -n "${ZORKAI_PROVIDER:-}" ] && [ "${ZORKAI_PROVIDER,,}" != openai ]; }; then
    echo "AI: OpenAI-compatible server ${OPENAI_BASE_URL:-<$ZORKAI_PROVIDER default>} model=${OPENAI_MODEL:-<hardcoded ids>} (NOT prod parity)"
  elif [ -n "${OPEN_AI_KEY:-}" ]; then
    echo "AI: real OpenAI API (prod parity)"
  fi
}

cmd_up() {
  local pr="${1:-}" game="${2:-}"; shift 2 || true
  [[ "$pr" =~ ^[0-9]+$ ]] || die "usage: $0 up <PR> <game> [--base] [--merge]"
  project_for "$game" >/dev/null
  local base=0 ref="head" noai=0
  for a in "$@"; do case "$a" in --base) base=1;; --merge) ref="merge";; --no-ai) noai=1;; *) die "unknown flag $a";; esac; done
  if [ "$noai" = 1 ]; then
    export OPENAI_BASE_URL="http://127.0.0.1:9/v1"; unset OPENAI_MODEL ZORKAI_PROVIDER
  elif [ -z "${OPEN_AI_KEY:-}${OPENAI_BASE_URL:-}${ZORKAI_PROVIDER:-}" ]; then
    die "no AI endpoint: set OPEN_AI_KEY (real OpenAI, prod parity) or OPENAI_BASE_URL/ZORKAI_PROVIDER (+OPENAI_MODEL), or pass --no-ai for engine-only"
  fi
  ensure_repo; mkdir -p "$PR_WORK_DIR"

  echo "== fetching PR #$pr ($ref) and origin/main"
  git -C "$ZORKAI_DIR" fetch --depth 200 origin main "+refs/pull/$pr/$ref:refs/heads/pr-$pr" \
    || die "could not fetch refs/pull/$pr/$ref (closed-unmergeable PRs have no merge ref; try without --merge)"

  local wt="$PR_WORK_DIR/pr-$pr"
  git -C "$ZORKAI_DIR" worktree remove --force "$wt" 2>/dev/null || true
  git -C "$ZORKAI_DIR" worktree add --force --detach "$wt" "pr-$pr" >/dev/null
  local sha mb; sha="$(git -C "$wt" rev-parse --short HEAD)"
  mb="$(git -C "$ZORKAI_DIR" merge-base origin/main "pr-$pr" 2>/dev/null || echo origin/main)"
  echo "   PR #$pr @ $sha  (worktree $wt)"
  echo "== files changed vs merge-base:"
  git -C "$ZORKAI_DIR" diff --stat "$mb" "pr-$pr" | tail -40

  local port; port="$(port_for "$game")"
  start "pr-$pr" "$wt" "$game" "$port"

  if [ "$base" = 1 ]; then
    local bwt="$PR_WORK_DIR/base-$pr"
    git -C "$ZORKAI_DIR" worktree remove --force "$bwt" 2>/dev/null || true
    git -C "$ZORKAI_DIR" worktree add --force --detach "$bwt" origin/main >/dev/null
    echo "   baseline origin/main @ $(git -C "$bwt" rev-parse --short HEAD)"
    start "base-$pr" "$bwt" "$game" "$((port + 100))"
  fi

  echo
  ai_note
  echo "export AB_TARGET_SHA=pr$pr-$sha"
  echo "PR:       AB_LOCAL_URL=http://127.0.0.1:$port   (default for --target local)"
  [ "$base" = 1 ] && echo "baseline: AB_LOCAL_URL=http://127.0.0.1:$((port + 100))"
  return 0
}

cmd_down() {
  local pr="${1:-}"; [[ "$pr" =~ ^[0-9]+$ ]] || die "usage: $0 down <PR>"
  for label in "pr-$pr" "base-$pr"; do
    local pidf="$PR_WORK_DIR/$label.pid"
    if [ -f "$pidf" ]; then
      local pid; pid="$(cat "$pidf")"
      pkill -P "$pid" 2>/dev/null || true; kill "$pid" 2>/dev/null || true
      rm -f "$pidf"; echo "stopped $label"
    fi
    git -C "$ZORKAI_DIR" worktree remove --force "$PR_WORK_DIR/$label" 2>/dev/null && echo "removed worktree $label" || true
  done
  git -C "$ZORKAI_DIR" worktree prune
}

cmd_status() {
  shopt -s nullglob
  for pidf in "$PR_WORK_DIR"/*.pid; do
    local label pid; label="$(basename "$pidf" .pid)"; pid="$(cat "$pidf")"
    if kill -0 "$pid" 2>/dev/null; then echo "$label running (pid $pid)"; else echo "$label dead (stale pid $pid)"; fi
  done
  git -C "$ZORKAI_DIR" worktree list 2>/dev/null || true
}

case "${1:-}" in
  up) shift; cmd_up "$@" ;;
  down) shift; cmd_down "$@" ;;
  status) cmd_status ;;
  *) sed -n '2,20p' "$0"; exit 1 ;;
esac
