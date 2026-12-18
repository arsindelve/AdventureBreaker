#!/usr/bin/env bash
# Run a ZorkAI pull request's backend locally so the AdventureBreaker harness can play it.
#
#   tools/zorkai-pr.sh up   <PR> <game> [--base] [--merge]   # worktree + build + start (+ main baseline)
#                                                            # --merge: the PR merged locally onto fresh origin/main
#   tools/zorkai-pr.sh down <PR>                             # stop servers, remove worktrees
#   tools/zorkai-pr.sh status
#
# game: zork | planetfall | stationfall
#
# Meant to run on the developer's own machine, next to their ZorkAI checkout.
#
# The backend runs in ZorkAI's self-hosted mode (ZORKAI_SELF_HOSTED=true): file-backed sessions and
# saves, no AWS. A working AI is MANDATORY (the parser is load-bearing). Its configuration comes from
# ZorkAI's gitignored repo-root .env, which is sourced ONLY inside the subshell that launches each
# server: it is never copied, printed, logged, or exported into this script's own environment.
# With no .env (a cloud session), the AI settings are taken from the environment instead.
# `up` fails unless a live AI probe against each started server succeeds.
#
# Ports: compose's 24/7 containers own 5100/5101/5103 (zork/planetfall/stationfall), so the PR
# backend runs at that port +100 (5200/5201/5203) and the --base origin/main backend at +200.
#
# Env: ZORKAI_DIR       ZorkAI checkout (default: ../ZorkAI next to this repo)
#      ZORKAI_ENV_FILE  the .env holding the AI config (default: $ZORKAI_DIR/.env)
#      PR_WORK_DIR      where worktrees, logs and save data go (default: $ZORKAI_DIR/../zorkai-pr)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ZORKAI_DIR="${ZORKAI_DIR:-$(cd "$here/.." && pwd)/ZorkAI}"
PR_WORK_DIR="${PR_WORK_DIR:-$(dirname "$ZORKAI_DIR")/zorkai-pr}"
ZORKAI_ENV_FILE="${ZORKAI_ENV_FILE:-$ZORKAI_DIR/.env}"

die() { echo "zorkai-pr: $*" >&2; exit 1; }

project_for() {
  case "$1" in
    zork)        echo "Lambda/src/Lambda" ;;
    planetfall)  echo "Planetfall-Lambda/src/Planetfall-Lambda" ;;
    stationfall) echo "Stationfall-Lambda/src/Stationfall-Lambda" ;;
    *) die "unknown game '$1' (zork|planetfall|stationfall)" ;;
  esac
}
port_for()     { case "$1" in zork) echo 5200;; planetfall) echo 5201;; stationfall) echo 5203;; esac; }
endpoint_for() { case "$1" in zork) echo ZorkOne;; planetfall) echo Planetfall;; stationfall) echo Stationfall;; esac; }

ensure_repo() {
  git -C "$ZORKAI_DIR" rev-parse --git-dir >/dev/null 2>&1 \
    || die "no ZorkAI checkout at $ZORKAI_DIR (set ZORKAI_DIR)"
  # AI config: the .env (local machine), else the environment (a cloud environment's saved
  # variables, e.g. OPEN_AI_KEY with the real key held as a network secret for api.openai.com).
  [ -f "$ZORKAI_ENV_FILE" ] || [ -n "${OPEN_AI_KEY:-}${OPENAI_BASE_URL:-}${ZORKAI_PROVIDER:-}" ] \
    || die "no AI config: no .env at $ZORKAI_ENV_FILE and no OPEN_AI_KEY/OPENAI_BASE_URL/ZORKAI_PROVIDER in the environment — local testing requires a working AI"
  command -v dotnet >/dev/null || die "dotnet SDK not found (need .NET 10)"
}

# AI probe: a narrator-on command no engine handler covers must come back with generated text, and
# the server log must show no AI_FAILURE. Proves the AI path is live, not just that the server booted.
ai_probe() {
  local label="$1" game="$2" port="$3" log="$PR_WORK_DIR/$1.log" url sid resp text
  url="http://127.0.0.1:$port/$(endpoint_for "$game")"; sid="ai-probe-$label-$$"
  curl -s -o /dev/null "$url?sessionId=$sid"
  resp="$(curl -s -m 120 -H 'Content-Type: application/json' -X POST "$url" \
    -d "{\"input\":\"sing a sea shanty to the ceiling\",\"sessionId\":\"$sid\",\"noGeneratedResponses\":false}")"
  text="$(printf '%s' "$resp" | python3 -c 'import json,sys
try: print((json.load(sys.stdin).get("response") or "").strip())
except Exception: print("")')"
  if grep -q "AI_FAILURE" "$log" || [ -z "$text" ] || [[ "$text" == *"has no effect on the game"* ]]; then
    grep -m3 "AI_FAILURE" "$log" || true
    die "$label: AI probe FAILED — the AI is not working; check the AI settings in $ZORKAI_ENV_FILE (log $log)"
  fi
  echo "   AI probe ok: ${text:0:100}"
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
  # .env is sourced inside this subshell only; the server inherits it, nothing else sees it.
  ( cd "$wt" && if [ -f "$ZORKAI_ENV_FILE" ]; then set -a && . "$ZORKAI_ENV_FILE" && set +a; fi && \
      ZORKAI_SELF_HOSTED=true ZORKAI_SAVE_DIR="$data" \
      ASPNETCORE_URLS="http://127.0.0.1:$port" ASPNETCORE_ENVIRONMENT=Production \
      nohup dotnet run --no-build -c Release --project "$proj" </dev/null >"$log" 2>&1 & echo $! >"$PR_WORK_DIR/$label.pid" ) >/dev/null 2>&1
  local pid; pid="$(cat "$PR_WORK_DIR/$label.pid")"
  for _ in $(seq 1 60); do
    kill -0 "$pid" 2>/dev/null || { tail -30 "$log"; die "$label exited during startup (log $log)"; }
    curl -s -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null && {
      echo "   up: http://127.0.0.1:$port/$(endpoint_for "$game")  (log $log)"
      ai_probe "$label" "$game" "$port"; return 0; }
    sleep 2
  done
  tail -30 "$log"; die "$label did not come up on :$port"
}

cmd_up() {
  local pr="${1:-}" game="${2:-}"; shift 2 || true
  [[ "$pr" =~ ^[0-9]+$ ]] || die "usage: $0 up <PR> <game> [--base] [--merge]"
  project_for "$game" >/dev/null
  local base=0 merge=0
  for a in "$@"; do case "$a" in --base) base=1;; --merge) merge=1;; *) die "unknown flag $a";; esac; done
  ensure_repo; mkdir -p "$PR_WORK_DIR"

  echo "== fetching PR #$pr head and origin/main"
  git -C "$ZORKAI_DIR" fetch --depth 200 origin main "+refs/pull/$pr/head:refs/heads/pr-$pr" \
    || die "could not fetch refs/pull/$pr/head"

  local wt="$PR_WORK_DIR/pr-$pr"
  git -C "$ZORKAI_DIR" worktree remove --force "$wt" 2>/dev/null || true
  if [ "$merge" = 1 ]; then
    # Merge locally onto the origin/main just fetched. GitHub's refs/pull/N/merge is recomputed
    # lazily and can still sit on an older main (PR #617: its merge ref predated #615 and so
    # silently undid it), which would put changes that are not the PR's into the "after" build.
    git -C "$ZORKAI_DIR" worktree add --force --detach "$wt" origin/main >/dev/null
    git -C "$wt" -c user.name=zorkai-pr -c user.email=zorkai-pr@localhost -c commit.gpgsign=false \
        merge --no-edit -q "pr-$pr" \
      || { git -C "$wt" merge --abort 2>/dev/null || true
           die "PR #$pr does not merge cleanly into origin/main (or the shallow fetch missed the merge base): test the head without --merge"; }
    echo "   merged PR head $(git -C "$ZORKAI_DIR" rev-parse --short "pr-$pr") into origin/main $(git -C "$ZORKAI_DIR" rev-parse --short origin/main)"
  else
    git -C "$ZORKAI_DIR" worktree add --force --detach "$wt" "pr-$pr" >/dev/null
  fi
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
  echo "export AB_TARGET_SHA=pr$pr-$sha"
  echo "PR:       export AB_LOCAL_URL=http://127.0.0.1:$port"
  [ "$base" = 1 ] && echo "baseline: export AB_LOCAL_URL=http://127.0.0.1:$((port + 100))"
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
