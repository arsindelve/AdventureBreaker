---
name: test
description: >-
  Verify ZorkAI changes by playing them. Two modes. RELEASE (`/test 1.6.5`, or `/test`
  for the latest): look up the release notes (the merged PRs / fixes), confirm the
  release deployed to prod, then smoke-test each shipped fix LIVE in production through
  the AdventureBreaker harness. PR (`/test PR 603`): check an unmerged ZorkAI pull
  request out into a worktree, build and run its backend LOCALLY (self-hosted, with a
  working AI — mandatory), read what the PR changes, and play-test those changes
  through the harness against the local build, with an origin/main baseline for
  before/after. Both report a pass/fail matrix; a broken fix is surfaced (release: filed
  as a regression on confirm; PR: reported back for the PR).
---

# test {release} | test PR {N} — verify ZorkAI changes by playing them

You verify that a ZorkAI **release** is actually live and that the fixes/features it
shipped work in **production**. Same harness, navigation, and discipline as `/play`,
but the goal is **confirmation**, not discovery: walk the release's changelog and prove
each item in prod. The valuable output is a clean pass/fail matrix — and a **loud flag**
if any shipped fix did not actually take in prod (a regression that escaped).

`$ARGUMENTS`:
- `PR <N>` / `pr <N>` / `#<N>` → **PR mode**: skip to [PR mode](#pr-mode--test-pr-n-unmerged-pr-local-build)
  at the end of this file. Everything below up to it is **release mode**.
- a release number / tag, e.g. `1.6.5` → release mode. If omitted, use the **latest**
  release.

## Prerequisites (check these first)

- **Working dir:** the AdventureBreaker repo; read `HANDOFF.md` at the repo root for
  cold-start context if you're new to the project.
- **Sibling ZorkAI checkout at `../ZorkAI`** (engine C# + the gitignored ZIL
  sub-checkouts `zork1/`/`planetfall-source/`) — needed to learn each fix's exact
  expected behavior and `file:line`. If absent, you can still verify against the PR/issue
  text, but note you couldn't cross-check the code.
- **GitHub MCP scope:** `arsindelve/zorkai` (release notes, PRs, issues, Actions/deploy,
  engine source) **and** `arsindelve/AdventureBreaker` (ledger commits). If zorkai isn't
  in scope you can't read the release or file a regression — tell the user.
- **Network:** outbound HTTPS to prod (the harness plays the live production backend).

**Read first:** `.claude/skills/_reference.md` — the `quiet` "no effect" sentinel and
signal-reading, the severity rubric (for grading any regression), ZIL dispatch, game
landmarks, and save/restore gotchas.

## White-box vs black-box (different from `/play`)

Here white-box is allowed *up front* — you must read the release's PRs, linked issues,
engine C# (`../ZorkAI`), and ZIL to learn the **expected** behavior (the exact strings,
states, and repros). But the actual prod **verification is black-box**: drive the game
through the harness like a player and observe what a player would see. So:
**white-box to learn what *should* happen; black-box to confirm it *does*.**

## Golden rules

1. **Confirm it's deployed before testing.** The harness hits live prod; if the release
   didn't deploy, you'd be testing old code. Verify the deploy succeeded first.
2. **Test the player-visible behavior, not the diff.** Reproduce each fix's symptom in
   prod and assert the corrected behavior (prefer a clean before→after: the PR/issue
   states the old broken behavior and the new expected one).
3. **Don't fake setup.** If an item needs a deep or special state you can't cleanly
   reach, say so and mark it **not smoke-tested** rather than asserting a pass. Credible
   matrix > green-washing.
4. **A regression is a real bug.** If a shipped fix doesn't work in prod, treat it like a
   `/play` find: confirm with the user, file a GH issue against `arsindelve/zorkai`,
   record it.
5. **Report honestly** — pass / fail / not-testable, with the actual prod output as
   evidence.

## Procedure

### 1. Identify the release and its contents
- Fetch the release notes:
  - specific: `mcp__github__get_release_by_tag` owner `arsindelve` repo `zorkai` tag `<num>`
  - latest: `mcp__github__get_latest_release` owner `arsindelve` repo `zorkai`
- Parse the **"What's Changed"** body into its PR list (numbers + titles).
- For each PR, learn the **expected behavior**: read the PR body (it usually has root
  cause + repro + expected output) via `mcp__github__pull_request_read`, the linked
  issue, and — for exact strings/states — the engine code/ZIL in `../ZorkAI`.
- **Classify** each item:
  - **Gameplay-testable** (a bug fix or feature with a reproducible in-game effect) →
    goes in the test plan.
  - **Not smoke-testable via play** (CI/infra bumps, model swaps, refactors, "never
    return 500" safety nets, save-state internals) → list as **➖ not gameplay-testable**
    with a one-line reason. Don't fake these.

### 2. Confirm the release deployed to prod
- The tag is the deployed version (`deploy.yml` runs `on: release: published`).
- List deploy runs and find this release's:
  `mcp__github__actions_list` method `list_workflow_runs`, owner `arsindelve`, repo
  `zorkai`, resource_id `deploy.yml`, `workflow_runs_filter: { event: release }`.
  - Match the run whose `display_title` == `<tag>`, requiring `status: completed`,
    `conclusion: success`, `event: release`.
  - The `actions_list` payload routinely exceeds the tool's token limit (~350K chars on a
    single line) and spills to a `tool-results/*.txt`. Parse it with python:
    ```bash
    python3 -c "import json,sys; d=json.load(open(sys.argv[1])); \
      [print(r['id'],r['event'],r['status'],r['conclusion'],r['display_title'],r['created_at']) \
       for r in d['workflow_runs']]" <file>
    ```
    Worked example (1.6.5): `28074443243 | release | completed | success | 1.6.5` → prod
    serving 1.6.5.
- If the deploy is still running, **wait** and re-check (don't poll with `sleep`; it
  finishes in a few minutes). If it failed, **stop** and report — prod is not serving
  this release.
- **Versioning + publishing facts:** releases follow a sequential **patch cadence**
  (1.6.1 → 1.6.2 → … ); the next tag is latest-patch + 1, target `main` (find latest via
  `mcp__github__get_latest_release` owner `arsindelve` repo `zorkai`). Release notes are
  the GitHub auto-generated "## What's Changed" PR list. There is **no
  create-release/create-tag/publish MCP tool** (only read: `list_releases`,
  `get_release_by_tag`, `get_tag`) — publishing a release tag on `main` triggers the prod
  deploy, so it's deliberately a **human action**. An agent only drafts a paste-ready body.

### 3. Build the test plan
For each gameplay-testable item, write down: **game** (zork/planetfall), **where**
(room/puzzle → spine target), **repro command(s)**, **expected** result (exact string or
state), and **narrator on/off** (static engine strings → either; narrator behavior →
`play` on; engine-truth → `quiet`).

### 4. Smoke-test each item in prod (black-box)
Use the same harness flow and discipline as `/play`:
```bash
cd /home/user/AdventureBreaker
export AB_RUNS_DIR=runs
export AB_TARGET_SHA=$(cd ../ZorkAI && git rev-parse --short origin/main 2>/dev/null || echo unknown)
python3 -m adventurebreaker.harness new --game <game> --target prod
python3 -m adventurebreaker.harness spine-run --count <N>     # drive to the area
python3 -m adventurebreaker.harness state                     # confirm position/inventory
python3 -m adventurebreaker.harness play  "<repro>"           # narrator on  (player view)
python3 -m adventurebreaker.harness quiet "<repro>"           # narrator off (engine truth)
```
- **Planetfall long-run setup:** after a fresh `new` and before a deep `spine-run`, you
  may disable the sleep+hunger clocks with
  `quiet "god mode no survival"` for deterministic positioning. This is a white-box
  setup affordance from ZorkAI Issue #277, not player-visible behavior. Record that the
  run used controlled setup, then verify the actual release behavior with ordinary
  `play`/`quiet` commands. Re-enable with `quiet "god mode survival"` when testing
  survival-clock behavior itself. Fine-grained toggles also exist:
  `god mode no sleep`, `god mode sleep`, `god mode no hunger`, `god mode hunger`.
  **Important:** the god-mode toggle is still a game command and consumes one
  Planetfall turn. If you run it at Deck Nine before replaying the spine, compensate by
  treating it as the first padding `wait`: set the run's `spine_pos` to `1` and run
  `spine-run --count (N-1)`. Otherwise the opening explosion timing shifts by one turn
  and the route can desync before the escape pod. Example:
  ```bash
  python3 -c "import json,pathlib; p=pathlib.Path('runs/<run>/state.json'); d=json.loads(p.read_text()); d['spine_pos']=1; p.write_text(json.dumps(d, indent=2))"
  python3 -m adventurebreaker.harness --run <run> spine-run --count $((N-1))
  ```
- **Planetfall `ResetTime` setup:** the walkthrough spine includes a test-only
  `ResetTime` setup before `slide shuttle access card through slot` in Alfie Control
  East. `spine-run` now handles this automatically — it issues
  `god mode reset time` (expect `God mode: chronometer reset to 2000.`) and then plays
  the card-slide step itself, instead of skipping it (the old skip silently left the
  shuttle unactivated and stranded the rest of the replay on the Kalamontee side).
  When driving manually, run the same two commands in that order. This is controlled
  setup for the chronometer gate, separate from `god mode no survival`.
- **Finding `<N>` (the step count for an area):** the walkthrough is
  `adventurebreaker/spine/<game>.json` — an ordered list of `{"cmd", "expect"}` steps;
  `spine-run --count N` replays steps `0..N-1`. Grep the spine for a landmark command or
  expected room name to get its index, then stop just before the step you want to probe.
  Quick lister:
  ```bash
  python3 -c "
  import json; s=json.load(open('adventurebreaker/spine/<game>.json'))
  steps=s['steps'] if isinstance(s,dict) else s
  for i,st in enumerate(steps):
      if '<keyword>' in (st.get('cmd') or '').lower(): print(i, st.get('cmd'), st.get('expect'))
  "
  ```
  Derive the index live (don't hard-code — it shifts if the spine is re-extracted).
- Assert the fixed behavior vs the PR's expected output. Where a clean before/after is
  known, show both sides in the report.
- Use `save`/`restore` to fork (restore also resets Planetfall's survival clock).
- **Respect the spine-desync trap:** no manual commands before a `spine-run`; start
  fresh and re-drive for each item that needs a different position (see Gotchas).

### 5. Report the matrix
Produce a table: each release item → ✅ verified / ❌ regressed / ➖ not gameplay-testable,
with the prod evidence (the actual response) for the ✅/❌ rows. State plainly which
items were and weren't exercised. Lead with any ❌.

### 6. If a fix regressed → confirm, file, record
1. Root-cause it white-box (`file:line` + ZIL if behavioral).
2. `AskUserQuestion` to confirm filing (options: **File it** · **Not a regression** ·
   **Keep checking**).
3. On confirm: file the GH issue against `arsindelve/zorkai` (use the issue template in
   the `/play` skill — root cause, ZIL evidence, impact, suggested fix, TDD plan; note
   it **regressed in `<release>`** and reference the PR that was supposed to fix it),
   then record:
   ```bash
   python3 -m adventurebreaker.harness finding --severity <S> --category <C> \
     --title "Regression in <release>: ..." --command "<repro>" --detail "..." \
     --evidence "..." --issue <N>
   ```

### 7. Commit + land the ledger / journal on `main` immediately
The harness writes journal/ledger entries during the run; commit them so the
verification is recorded. This is append-only telemetry, not reviewed code, so it
should reach `main` right away rather than sit in a review-pending PR. **`main` has
branch protection — a raw `git push` straight to it is rejected with HTTP 403**
(confirmed; no bypass), so the mechanism is: commit on a short-lived branch, then
immediately create **and merge** the PR via the GitHub API in the same turn — don't
wait for review or CI. The signing server often 503s — bypass it. `main` moves often
(concurrent sessions), so fetch + rebase onto `origin/main` before branching off:
```bash
git add -A
git -c commit.gpgsign=false commit --no-gpg-sign -m "Smoke-test <release> in prod: <summary>"
git fetch origin main && git rebase origin/main
git checkout -b ledger-smoke-test-<release>
git push -u origin ledger-smoke-test-<release>
```
Then `mcp__github__create_pull_request` (base `main`) immediately followed by
`mcp__github__merge_pull_request` on the same PR — no gap. If the rebase (or the PR
merge) conflicts, it's almost always the append-only ledger files — resolve per
`_reference.md` §7 (union the `*.jsonl` lines, regenerate `FINDINGS.md`/`state.json`/
`MAP.md`, renumbering any colliding `AB-NNN` ids), then continue.

## Reference (shared with `/play`)

**Harness (player surface):** `new --game <g> --target prod` · `state` · `play <cmd>` ·
`quiet <cmd>` · `spine-run --count N` · `save <name>` · `saves` · `restore <id|name>` ·
`finding ...` · `cover ...` · `report`.

**GitHub MCP:** `get_release_by_tag` / `get_latest_release`, `pull_request_read`,
`issue_read`, `actions_list` (deploy verification), `issue_write` (regression filing).

**Repos:** issues → `arsindelve/zorkai`; ledger commits → AdventureBreaker `main`,
landed immediately via a short-lived branch + self-merged PR (`main` is
branch-protected — no raw `git push` to it).

## PR mode — `/test PR <N>` (unmerged PR, local build)

Same goal and discipline as release mode — learn the **expected** behavior white-box,
confirm it **black-box** through the harness — but against a **local build of the PR's
head**, not prod. There's no deploy to verify; instead you stand the PR up yourself.

### Hard requirements
- **A working AI. Non-negotiable.** The parser is load-bearing: without an AI the engine
  only handles movement/look/wait and everything else comes back empty — that is not the
  game under test. `tools/zorkai-pr.sh up` enforces this with a live AI probe (a
  narrator-on command must return generated text and the log must show no `AI_FAILURE`);
  if `up` fails the probe, **stop and tell the user** — never test without AI, never
  mark items ✅ from an AI-less run.
- **Where the AI config comes from** (the script handles both; never read, print, copy
  or commit it yourself):
  - **User's machine (normal case):** ZorkAI's gitignored repo-root `.env`
    (`$ZORKAI_DIR/.env`). Worktrees don't carry gitignored files, so the script sources
    it from the main checkout **only inside the subshell that launches each server**.
  - **Cloud session:** no `.env`; the cloud environment's saved settings supply it
    (the `AdventureBreaker` environment, whose setup script installs .NET 10). Either:
    - env var `OPEN_AI_KEY` holding the real key (plain text, readable in-session), or
    - env var `OPEN_AI_KEY=placeholder` plus a **network secret** for host
      `api.openai.com` holding the real key (the proxy injects it; the value never
      enters the container).
    Not both: a saved network secret **overwrites** the `Authorization` header on every
    request to `api.openai.com`, so a stale secret beats a correct env var. Env vars are
    read at session start — a change needs a new session. Quick check (no key printed):
    `curl -s -H "Authorization: Bearer ${OPEN_AI_KEY}" https://api.openai.com/v1/models`
    must list models, not `invalid_api_key`.
- **.NET 10 SDK** (`dotnet --version`) and a ZorkAI checkout (`ZORKAI_DIR`, default
  `../ZorkAI`).

### 1. Learn what the PR changes (white-box)
- PR title/body/linked issue: GitHub MCP `pull_request_read` (owner `arsindelve`, repo
  `zorkai`) or, on the user's machine, `gh pr view <N> --repo arsindelve/zorkai`. The
  body usually has the repro + expected output; the linked issue has the original bug.
- The code: `up` prints the diffstat vs the merge-base; read the full diff in the
  worktree (`git -C "$PR_WORK_DIR/pr-<N>" diff origin/main...HEAD`). The PR's **new
  tests** are the best spec — their inputs and asserted strings are exactly what to
  replay through the harness.
- **Classify** each change exactly as in release-mode step 1: gameplay-testable → test
  plan; not testable via play (TTS/`/narrate` audio, infra, refactors, model swaps) →
  ➖ with a one-line reason.

### 2. Stand it up
```bash
cd /home/user/AdventureBreaker            # or wherever AdventureBreaker lives
tools/zorkai-pr.sh up <N> <game> --base   # game: zork | planetfall | stationfall
```
- Fetches `refs/pull/<N>/head` (works for any PR, open or closed; `--merge` tests
  GitHub's merge ref instead), creates a worktree at `$PR_WORK_DIR/pr-<N>`, builds that
  game's backend (`Lambda` / `Planetfall-Lambda` / `Stationfall-Lambda`), runs it
  self-hosted (file-backed saves, no AWS), and AI-probes it.
- `--base` does the same for `origin/main` → **before/after** on demand. Always use it
  when the PR is a fix: show the bug on base and the fix on the PR.
- Ports: PR = compose port **+100** (zork 5200, planetfall 5201, stationfall 5203);
  baseline = **+200** (5300/5301/5303) — the user's 24/7 compose containers keep
  5100–5103. `up` prints the exact `AB_LOCAL_URL` / `AB_TARGET_SHA` exports.
- A PR touching several games: run `up` per game (one server per game per PR). The games
  share the PR's worktree (a later `up` reuses it), and each server has its own
  `pr-<N>-<game>` pid, log and save data.
- Build failure = a finding about the PR itself; report it (with the build error) and stop.

### 2b. Web-client PRs (`*web.client/`, `shared-web-types/`)
The harness talks to the backend over HTTP, so it can't see a change that is only in the
web clients. Test those in a browser instead, against the local backend from step 2:
- In the PR worktree: `npm ci --legacy-peer-deps` at the root (it's a workspace), then
  each client's `npx jest` and `npx tsc --noEmit`. The Playwright suites pin
  `@playwright/test` 1.59.x, which doesn't match the preinstalled browser. Run them through
  a local wrapper config that sets
  `use.launchOptions.executablePath: '/opt/pw-browsers/chromium'`. Run them one at a time:
  both clients' `webServer` is Vite on 5173, and `reuseExistingServer` would run one
  client's tests against the other client's page.
- To play it yourself: set the client's `config.json` `base_url` to the local backend
  (`http://localhost:5200/ZorkOne`, `http://localhost:5201/Planetfall`). Only the scratch
  worktree's copy changes. Start `npx vite --port <p> --strictPort` per client, and use a
  baseline worktree at the merge-base for before/after. Then drive it with the global
  `playwright` (`NODE_PATH=$(npm root -g)`) as a player would.
- Block analytics with `page.route(/mixpanel\.com/, …)`. A bare `/mixpanel/` also matches
  Vite's `node_modules/.vite/deps/mixpanel-browser.js`, and the app renders a blank page.
- Self-hosted mode has no TTS client, so responses carry no `narrationToken` and the
  narrator stays silent. To check that the client would speak, add a token to the game
  responses (`page.route` + `route.fetch()`) and answer `/narrate` with 204. Actual audio
  is ➖. Room artwork comes from `zorkai-assets.s3…/locations/`; answer those requests with
  a stub image so the plate renders.
- Check layout claims at real laptop viewport heights too, not only 1280×900: about
  657 (1366×768), 730 (1536×864) and 789 (MacBook Air 1440×900).

### 3. Test (black-box, harness)
```bash
export AB_RUNS_DIR=<scratch>/runs AB_COVERAGE_DIR=<scratch>/coverage   # NEVER the committed ledger
export AB_TARGET_SHA=pr<N>-<sha>                                        # from `up`
export AB_LOCAL_URL=http://127.0.0.1:5201                               # PR (5301 = baseline)
python3 -m adventurebreaker.harness new --game <game> --target local
python3 -m adventurebreaker.harness spine-run --count <N>
python3 -m adventurebreaker.harness play  "<repro>"
python3 -m adventurebreaker.harness quiet "<repro>"
```
- **Isolate the ledger:** unmerged code must never land in `coverage/` (it's the prod
  record). `AB_COVERAGE_DIR` pointed at scratch keeps journal/findings out of the repo;
  check `git status` shows nothing under `coverage/` afterwards.
- For before/after, run the identical sequence with `AB_LOCAL_URL` on the baseline port
  (a separate `new` run per server; runs remember their target but `AB_LOCAL_URL` is read
  per command, so keep it exported to match the run you're driving).
- Everything else from release-mode step 4 applies: spine-desync trap, god-mode setup
  rules, `play` vs `quiet`, save/restore forking.
- Also probe the **edges** of the change (`_reference.md` §2) — a PR is the cheapest
  moment to catch a bad fix. If the AI is not OpenAI (e.g. an Ollama model via
  `OPENAI_BASE_URL`), treat narrator/parser oddities as possibly model-induced — A/B them
  against the baseline running the same model before blaming the PR.
- The server logs are `$PR_WORK_DIR/pr-<N>-<game>.log` / `base-<N>-<game>.log`. Check them for
  exceptions/`AI_FAILURE` when a response looks wrong.

### 4. Report, then tear down
- Matrix: each PR change → ✅ works / ❌ broken / ➖ not gameplay-testable, with the local
  response as evidence and the baseline response beside it where you ran before/after.
  Lead with any ❌. Say which game(s), the PR head SHA, and which AI it ran against.
- A ❌ is feedback on the **PR**, not a prod bug: report it to the user with repro +
  `file:line`. Don't file a zorkai issue or comment on the PR unless the user asks; no
  `finding`/ledger entry (the code isn't shipped).
- `tools/zorkai-pr.sh down <N>` stops every server for the PR (all games, PR and
  baseline) and removes the worktrees. `status` lists what's running. Don't leave servers
  up, and stop any Vite servers and baseline web worktree you started in step 2b too.

## Gotchas (same hazards as `/play`)

- **Spine-desync trap:** manual commands before `spine-run` desync the walkthrough
  (state diverges, inventory/score reset). Start **fresh** per position; use
  `save`/`restore` to fork instead of interleaving.
- **Survival clocks (Planetfall):** sleep/hunger can kill you mid-test. For long deep
  positioning runs, use the controlled setup command `quiet "god mode no survival"`
  immediately after a fresh `new` to disable both clocks, then `spine-run`; document this
  in the report. `quiet "god mode survival"` re-enables them. Do not use the toggle when
  the item under test is survival-clock behavior. The toggle consumes a turn, so for the
  opening Deck Nine spine set `spine_pos=1` before replaying; otherwise timed events are
  one turn ahead of the spine expectations.
- **Chronometer gate (Planetfall Alfie):** sleep/hunger toggles do not affect
  `CurrentTime`. If the spine reaches Alfie after `CurrentTime > 6000`, the shuttle card
  is rejected with the evening-hours authorization message. Use
  `quiet "god mode reset time"` at the walkthrough's `ResetTime` point; prod should set
  the chronometer to `2000`, after which the shuttle card activates Alfie.
- **NPCs wander (Floyd):** `wait` for "Floyd back!" / confirm presence in `state` before
  show/give/conversation checks.
- **god mode is white-box** and can transiently reset live state (e.g. deactivate Floyd)
  — avoid during black-box verification; re-check `state` if used for setup.
- **Big Actions output:** `actions_list` can blow the token limit and spill to a file —
  parse with `python3`/`jq`, slicing by char range.
- **Don't over-claim:** confounded runs (desync, flake, missing item) → re-run clean or
  mark not-tested; never log a pass/fail you didn't actually observe.
