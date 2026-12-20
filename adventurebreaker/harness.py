"""AdventureBreaker CLI -- the surface the interactive driver (Claude) drives.

Every `play` auto-runs the deterministic oracles, prints a verdict, and records
a transcript line. The human/LLM driver supplies the adversarial commands and
calls `finding` when the narrator (or engine) does something wrong.

Examples:
    python3 -m adventurebreaker.harness new --game zork --target prod
    python3 -m adventurebreaker.harness spine-run --count 12      # advance via walkthrough
    python3 -m adventurebreaker.harness play examine the troll    # probe (narrator on)
    python3 -m adventurebreaker.harness quiet open mailbox        # engine only (no narrator)
    python3 -m adventurebreaker.harness finding --severity high --category narrator \
        --title "Narrator describes dead troll as alive" --command "examine troll" \
        --detail "After killing the troll, examining it says it 'brandishes its axe'."
"""
from __future__ import annotations

import argparse
import json
import random
import string
import sys
from dataclasses import asdict
from pathlib import Path

from . import config, coverage, oracles
from .client import ApiClient
from .ledger import Run, RUNS_DIR
from .models import GameResponse

SEV_ICON = {"info": "·", "low": "▽", "medium": "△", "high": "✖", "critical": "‼"}
SPINE_DIR = Path(__file__).resolve().parent / "spine"


# -- helpers ----------------------------------------------------------------
def _gen_id(n=15):
    return "".join(random.choices(string.ascii_letters + string.digits, k=n))


def _load_run(name=None) -> Run:
    name = name or Run.current_name()
    if not name:
        sys.exit("No current run. Create one with: new --game <zork|planetfall>")
    return Run.load(name)


def _client(run: Run) -> ApiClient:
    c = config.resolve(run.game, run.target)
    return ApiClient(c["base_url"], c["endpoint"])


def _spine(game: str) -> dict:
    fname = config.GAME_BACKENDS[game]["spine"]
    return json.loads((SPINE_DIR / fname).read_text())


def _print_state(g: GameResponse):
    print(f"--- {g.short()}")
    if g.actions_from_location:
        print(f"    actions@loc: {list(g.actions_from_location.keys())}")


def _print_hits(hits):
    if not hits:
        print("--- oracles: clean")
        return
    print(f"--- oracles: {len(hits)} hit(s)")
    for h in hits:
        icon = SEV_ICON.get(h.severity, "?")
        line = f"  {icon} [{h.severity}/{h.category}/{h.layer}] {h.title}"
        if h.detail:
            line += f" — {h.detail}"
        print(line)
        if h.evidence:
            print(f"      > {h.evidence}")


def _record_and_judge(run: Run, command: str, narrator: bool, result, *,
                      spine_expect=None):
    cfg = config.resolve(run.game, run.target)
    prev = GameResponse.from_json(run.last_response) if run.last_response else None
    hits = oracles.run_all(command, result, prev, cfg["max_score"])
    g = result.game()

    # Spine golden-transcript check (only meaningful on successful replay).
    spine_ok = None
    if spine_expect:
        text = (g.response if g else "") or result.raw_text or ""
        missing = [e for e in spine_expect if e not in text]
        spine_ok = not missing
        if missing:
            hits.append(oracles.OracleHit(
                "spine_divergence", "L2", "low", "consistency",
                "Spine expected-output not found (bug OR live-RNG divergence)",
                f"missing={missing!r}", oracles._clip(text)))

    run.turn += 1
    entry = {
        "turn": run.turn, "command": command, "narrator": narrator,
        "status": result.status, "latency_ms": result.latency_ms,
        "transport_error": result.transport_error,
        "location": g.location_name if g else None,
        "score": g.score if g else None, "moves": g.moves if g else None,
        "time": g.time if g else None,
        "exits": g.exits if g else None,
        "inventory": g.inventory if g else None,
        "response": g.response if g else result.raw_text,
        "spine_expect": spine_expect, "spine_ok": spine_ok,
        "hits": [asdict(h) for h in hits],
    }
    run.append_transcript(entry)
    if g is not None:
        run.last_response = g.raw
    run.save()

    # Passive auto-cover: every probe accrues coverage durably (committed), so
    # the next run's `frontier` knows what's already been walked.
    worst = "clean"
    for h in hits:
        if oracles.SEVERITIES.index(h.severity) > (
                oracles.SEVERITIES.index(worst) if worst in oracles.SEVERITIES else -1):
            worst = h.severity
    coverage.log_event(
        game=run.game, target=run.target, run_id=run.name,
        session_id=run.session_id, area=(g.location_name if g else None),
        command=command, result=("hit" if hits else "clean"), severity=worst)
    return g, hits


# -- commands ---------------------------------------------------------------
def cmd_new(args):
    cfg = config.resolve(args.game, args.target)
    name = args.name or args.run or f"{args.game}-{args.target}-{_gen_id(4)}"
    run = Run(name=name, game=args.game, target=args.target,
              session_id=_gen_id(), client_id=_gen_id())
    run.make_current()
    client = _client(run)
    res = client.init(run.session_id)
    print(f"== new run '{name}' :: {cfg['name']} @ {cfg['target']} ({cfg['url']})")
    print(f"== session={run.session_id} client={run.client_id}")
    g = res.game()
    if g:
        print(g.response)
        _print_state(g)
        run.last_response = g.raw
    else:
        print("!! init failed:", res.status, res.transport_error, res.raw_text[:300])
    run.save()


def cmd_use(args):
    run = Run.load(args.run)
    run.make_current()
    print(f"current run -> {run.name} ({run.game}@{run.target}) turn={run.turn} "
          f"spine_pos={run.spine_pos}")


def cmd_state(args):
    run = _load_run(args.run)
    res = _client(run).init(run.session_id)
    g = res.game()
    if g:
        # GET returns the whole session log in `response`; show only its tail.
        tail = (g.response or "").strip().splitlines()[-4:]
        print("\n".join(tail))
        _print_state(g)
    else:
        print("!! state failed:", res.status, res.transport_error)


def _play(args, narrator: bool):
    run = _load_run(args.run)
    command = " ".join(args.command).strip()
    res = _client(run).play(run.session_id, command, narrator=narrator)
    tag = "narrator" if narrator else "quiet"
    print(f"> {command}    ({tag}) [HTTP {res.status}, {res.latency_ms}ms]")
    g, hits = _record_and_judge(run, command, narrator, res)
    print((g.response if g else res.raw_text) or "(no body)")
    if g:
        _print_state(g)
    _print_hits(hits)


def cmd_play(args):
    _play(args, narrator=True)


def cmd_quiet(args):
    _play(args, narrator=False)


def cmd_spine(args):
    run = _load_run(args.run)
    spine = _spine(run.game)
    steps = spine["steps"]
    start = args.frm if args.frm is not None else run.spine_pos
    end = min(start + args.count, len(steps))
    print(f"spine '{run.game}': pos={run.spine_pos}/{len(steps)}  showing {start}..{end-1}")
    for i in range(start, end):
        s = steps[i]
        flag = "" if s["http_replayable"] else "  [GOD-MODE: not replayable]"
        print(f"  {i:3d}  {s['cmd']!r:30}  expect={s['expect'][:1]}{flag}")


def cmd_spine_run(args):
    run = _load_run(args.run)
    spine = _spine(run.game)
    steps = spine["steps"]
    client = _client(run)
    narrator = args.narrator
    n = 0
    while n < args.count and run.spine_pos < len(steps):
        s = steps[run.spine_pos]
        if not s["http_replayable"]:
            # A "ResetTime" setup IS replayable over HTTP now ("god mode reset time", zorkai #451):
            # issue the reset, then fall through and play the step normally. Skipping a *stateful*
            # step is fatal - the planetfall spine's only flagged step (176, the shuttle-activation
            # card slide) silently stranded a run on the wrong side of the map when skipped.
            if s.get("setup") == "ResetTime":
                setup_res = client.play(run.session_id, "god mode reset time", narrator=False)
                _record_and_judge(run, "god mode reset time", False, setup_res)
                print(f"  [{run.spine_pos}] setup ResetTime -> god mode reset time")
            else:
                print(f"  [{run.spine_pos}] SKIP god-mode step {s['cmd']!r} "
                      f"(setup {s.get('setup')!r} not HTTP-replayable; expect divergence "
                      f"if this step changes state)")
                run.spine_pos += 1
                run.save()
                continue
        res = client.play(run.session_id, s["cmd"], narrator=narrator)
        g, hits = _record_and_judge(run, s["cmd"], narrator, res,
                                    spine_expect=s["expect"])
        loc = g.location_name if g else "?"
        sc = g.score if g else "?"
        ok = "ok" if not any(h.oracle == "spine_divergence" for h in hits) else "DIVERGE"
        sev = max((h.severity for h in hits), default="clean",
                  key=lambda x: oracles.SEVERITIES.index(x) if x in oracles.SEVERITIES else 0)
        print(f"  [{run.spine_pos:3d}] {s['cmd']!r:28} -> [{loc}] score={sc} "
              f"{ok}  oracles:{sev}")
        for h in hits:
            if h.severity in ("high", "critical") or (args.verbose and h.severity != "low"):
                print(f"        {SEV_ICON.get(h.severity,'?')} [{h.severity}/{h.category}] "
                      f"{h.title} — {h.detail}")
        run.spine_pos += 1
        run.save()
        n += 1
    print(f"spine_pos now {run.spine_pos}/{len(steps)}")


def cmd_save(args):
    run = _load_run(args.run)
    res = _client(run).save(run.session_id, run.client_id, args.name)
    print(f"save '{args.name}': HTTP {res.status} {res.latency_ms}ms")
    print(res.raw_text[:400])


def cmd_saves(args):
    run = _load_run(args.run)
    res = _client(run).list_saves(run.client_id)
    print(f"saves: HTTP {res.status}")
    try:
        for s in (json.loads(res.raw_text) or []):
            print(f"  {s.get('id')}  {s.get('name')!r}  {s.get('date')}")
    except Exception:
        print(res.raw_text[:400])


def resolve_save_id(saves_raw: str, ref: str) -> str:
    """The backend restores by save id only; `save <name>` checkpoints are referred to by name.

    Given the raw `saves` listing, return `ref` unchanged when it is already an id (or nothing in the
    listing matches it), otherwise the id of the newest save with that name. Without this, `restore
    <name>` sends the name as the id and the backend answers HTTP 500 ("had empty game data").
    """
    try:
        saves = [s for s in (json.loads(saves_raw) or []) if isinstance(s, dict)]
    except Exception:
        return ref
    if any(s.get("id") == ref for s in saves):
        return ref
    named = [s for s in saves if s.get("name") == ref and s.get("id")]
    if not named:
        return ref
    return max(named, key=lambda s: str(s.get("date") or ""))["id"]


def cmd_restore(args):
    run = _load_run(args.run)
    client = _client(run)
    save_id = resolve_save_id(client.list_saves(run.client_id).raw_text, args.id)
    res = client.restore(run.session_id, run.client_id, save_id)
    g = res.game()
    shown = args.id if save_id == args.id else f"{args.id} ({save_id})"
    print(f"restore {shown}: HTTP {res.status}")
    if g:
        run.last_response = g.raw
        run.save()
        print(g.response)
        _print_state(g)
    else:
        print(res.raw_text[:400])


def cmd_finding(args):
    run = _load_run(args.run)
    g = GameResponse.from_json(run.last_response) if run.last_response else None
    finding = {
        "severity": args.severity, "category": args.category,
        "title": args.title, "detail": args.detail or "",
        "evidence": args.evidence or "", "command": args.command,
        "source": "driver", "location": g.location_name if g else None,
        "repro": args.repro or "",
    }
    run.add_finding(finding)

    # Persist durably (coverage/ is committed, runs/ is ephemeral) and mark the
    # coverage cell so `frontier` stops surfacing an area we've already broken.
    fid = coverage.record_finding({
        "game": run.game, "target": run.target,
        "area": args.area or (g.location_name if g else None),
        "category": args.category, "severity": args.severity,
        "title": args.title, "detail": args.detail or "", "command": args.command,
        "status": (f"filed#{args.issue}" if args.issue else "open"),
    })
    coverage.log_event(
        game=run.game, target=run.target, run_id=run.name, session_id=run.session_id,
        area=args.area or (g.location_name if g else None), command=args.command or "",
        result="hit", severity=args.severity, category=args.category, finding_id=fid)
    print(f"recorded [{args.severity}] {args.title}  ({fid})")
    print(f"per-run ledger: {run.dir / 'findings.md'}")
    print(f"durable ledger: {coverage.COVERAGE_DIR / 'FINDINGS.md'}")


def cmd_cover(args):
    """Explicitly record a coverage event with a precise category (categories the
    command verb can't reveal: narrator-hallucination, character-break, etc.)."""
    run = _load_run(args.run)
    g = GameResponse.from_json(run.last_response) if run.last_response else None
    coverage.log_event(
        game=run.game, target=run.target, run_id=run.name, session_id=run.session_id,
        area=args.area or (g.location_name if g else None),
        command=args.command or "", result=args.result, severity=args.severity,
        category=args.category)
    print(f"covered: {run.game} / {args.area or (g.location_name if g else '?')} "
          f"/ {args.category} -> {args.result}")


def cmd_frontier(args):
    game = args.game or _load_run(args.run).game
    rows = coverage.frontier(game, top=args.top)
    if not rows:
        print(f"frontier[{game}]: nothing untested (or no areas seeded). "
              "Run `roll-up` or seed coverage/areas.json.")
        return
    print(f"frontier[{game}] — next {len(rows)} avenue(s) to test "
          f"(target_sha {coverage._target_sha()}):")
    for r in rows:
        flag = " (known-issue area)" if r.get("known_issue") else ""
        print(f"  [{r['priority']}] {r['area']:<26} {r['category']:<24} "
              f"{r['reason']}{flag}")


def cmd_rollup(args):
    state = coverage.rollup()
    cells = state["cells"]
    print(f"rolled up {len(coverage.load_journal())} event(s) -> {len(cells)} cell(s)")
    print(f"map:      {coverage.COVERAGE_DIR / 'MAP.md'}")
    print(f"state:    {coverage.COVERAGE_DIR / 'state.json'}")


def cmd_import_issues(args):
    """Read a JSON array of open issues from stdin (or --file) and snapshot it so
    the frontier de-prioritizes already-known areas. Items: {number,title,areas}."""
    raw = Path(args.file).read_text() if args.file else sys.stdin.read()
    issues = json.loads(raw)
    if isinstance(issues, dict):
        issues = issues.get("issues", [])
    n = coverage.import_issues(issues)
    print(f"imported {n} known issue(s) -> {coverage.COVERAGE_DIR / 'known_issues.json'}")


def cmd_report(args):
    run = _load_run(args.run)
    findings = run.load_findings()
    print(f"run {run.name}: {len(findings)} finding(s), turn={run.turn}, "
          f"spine_pos={run.spine_pos}")
    by = {}
    for f in findings:
        by[f.get("severity")] = by.get(f.get("severity"), 0) + 1
    for s in reversed(oracles.SEVERITIES):
        if s in by:
            print(f"  {s}: {by[s]}")
    print(f"ledger: {run.dir / 'findings.md'}")
    print(f"transcript: {run.dir / 'transcript.jsonl'}")


def build_parser():
    p = argparse.ArgumentParser(prog="adventurebreaker")
    p.add_argument("--run", help="run name (defaults to current)")
    sub = p.add_subparsers(dest="cmd", required=True)

    sp = sub.add_parser("new"); sp.set_defaults(func=cmd_new)
    sp.add_argument("--game", required=True, choices=list(config.GAME_BACKENDS))
    sp.add_argument("--target", default="prod", choices=["prod", "local"])
    sp.add_argument("--name", default=None, help="run name (default: autogenerated)")

    sp = sub.add_parser("use"); sp.set_defaults(func=cmd_use)
    sp.add_argument("run")

    sub.add_parser("state").set_defaults(func=cmd_state)

    sp = sub.add_parser("play"); sp.set_defaults(func=cmd_play)
    sp.add_argument("command", nargs="+")
    sp = sub.add_parser("quiet"); sp.set_defaults(func=cmd_quiet)
    sp.add_argument("command", nargs="+")

    sp = sub.add_parser("spine"); sp.set_defaults(func=cmd_spine)
    sp.add_argument("--from", dest="frm", type=int, default=None)
    sp.add_argument("--count", type=int, default=15)

    sp = sub.add_parser("spine-run"); sp.set_defaults(func=cmd_spine_run)
    sp.add_argument("--count", type=int, default=10)
    sp.add_argument("--narrator", action="store_true", help="keep narrator on while advancing")
    sp.add_argument("--verbose", action="store_true")

    sp = sub.add_parser("save"); sp.set_defaults(func=cmd_save)
    sp.add_argument("name")
    sub.add_parser("saves").set_defaults(func=cmd_saves)
    sp = sub.add_parser("restore"); sp.set_defaults(func=cmd_restore)
    sp.add_argument("id", help="save id, or the name given to `save` (newest save with that name)")

    sp = sub.add_parser("finding"); sp.set_defaults(func=cmd_finding)
    sp.add_argument("--severity", required=True, choices=oracles.SEVERITIES)
    sp.add_argument("--category", required=True)
    sp.add_argument("--title", required=True)
    sp.add_argument("--detail", default="")
    sp.add_argument("--evidence", default="")
    sp.add_argument("--command", default=None)
    sp.add_argument("--repro", default="")
    sp.add_argument("--area", default=None, help="coverage area (defaults to current location)")
    sp.add_argument("--issue", default=None, help="GitHub issue number once filed")

    sub.add_parser("report").set_defaults(func=cmd_report)

    # -- coverage (persistent, cross-run) -----------------------------------
    sp = sub.add_parser("cover"); sp.set_defaults(func=cmd_cover)
    sp.add_argument("--category", required=True, choices=coverage.CATEGORIES)
    sp.add_argument("--result", default="clean", choices=["clean", "hit", "na"])
    sp.add_argument("--severity", default="clean")
    sp.add_argument("--area", default=None)
    sp.add_argument("--command", default=None)

    sp = sub.add_parser("frontier"); sp.set_defaults(func=cmd_frontier)
    sp.add_argument("--game", default=None, choices=list(config.GAME_BACKENDS))
    sp.add_argument("--top", type=int, default=25)

    sub.add_parser("roll-up").set_defaults(func=cmd_rollup)

    sp = sub.add_parser("import-issues"); sp.set_defaults(func=cmd_import_issues)
    sp.add_argument("--file", default=None, help="JSON file (default: stdin)")

    return p


def main(argv=None):
    args = build_parser().parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()
