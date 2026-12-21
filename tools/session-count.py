#!/usr/bin/env python3
"""session-count.py — the fleet session-cap tally, scripted (Drew, 2026-10-31).

Implements Drew's counting rule (2026-10-30) for the OpenChamber
conductor's capacity line, replacing per-cycle model arithmetic:

  The cap (30) counts only UNFINISHED ROOT sessions. A session in the
  /api/session list counts iff: root (no parentID), time.archived
  unset, and no terminal outcome recorded. Subsessions, archived
  sessions, and finished sessions never count. Sessions are only
  counted here — never modified, archived, or deleted.

Data sources (laptop OpenChamber, read from the laptop over the agent):
  GET /api/session?limit=200[&cursor=...]  -> {"data": [...], "cursor": {"next": ...}}
  GET /api/session-activity                -> {"sessions": {id: {...}}}  (cross-check)

The list endpoint is paginated and the server validates limit <= 200:
the pre-2026-11-29 version of this script asked for limit=1000, the
server answered an InvalidRequestError payload (no 'data' key), the
script exited 3, and every conductor cycle global-stopped at the
enumeration step — the conductor silence filed as code#16546 (last
completed cycle 2026-11-28T08:40Z). The fetch now pages at the server's
maximum, chains the opaque `cursor.next` token, and stops early once
every session-activity id is covered (the list is newest-first and
only supplies classification fields for activity ids, so older pages
past full coverage add nothing).

Usage:
  session-count.py                     fetch live via the laptop agent
  session-count.py --list F --activity F
                                       read payloads from files instead
  session-count.py --json              also print the machine-readable tally

Population: the session-activity map (the live/recent window). The
/api/session list is full history and only supplies each activity
session's parentID / time.archived / outcome for classification.

Output (stdout), always exactly one capacity line first:
  unfinished roots N / 30 (raw listed M = archived A + finished F + subsessions S + unfinished N)
followed by one "UNFIN <id> <title>" line per unfinished root, and a
NOTE line when some activity sessions have no list record (counted
as neither finished nor unfinished). Exit 0 on success; exit 3 when
the enumeration itself failed (the conductor's global-stop condition).
"""
import argparse
import json
import subprocess
import sys
import urllib.parse

CAP = 30
AGENT = "/home/hatch/tools/laptop-agent.py"
BASE = "http://localhost:3000"

# The server rejects limit > 200 with an InvalidRequestError payload
# (verified live 2026-11-29); 200 is its maximum page size.
PAGE_LIMIT = 200
# Hard bound on pagination so a misbehaving cursor can never loop the
# enumeration forever: 50 pages x 200 = 10,000 list records, well past
# the depth at which the live activity window was fully covered when
# this bound was set (~6,000 records, 2026-11-29).
MAX_PAGES = 50


def _agent_json(remote, timeout=120):
    """Run one curl on the laptop via the agent and parse its JSON body.

    Any transport or parse failure is an enumeration failure: exit 3.
    """
    try:
        out = subprocess.run(
            [AGENT, "exec", "--shell", "--timeout", str(timeout), "--", remote],
            capture_output=True, text=True, timeout=timeout + 30
        )
    except Exception as e:  # agent client itself failed to run
        print(f"session-count: fetch failed: {e}", file=sys.stderr)
        sys.exit(3)
    if out.returncode != 0:
        print(
            f"session-count: fetch failed (rc={out.returncode}): "
            f"{out.stderr.strip()[:200]}",
            file=sys.stderr,
        )
        sys.exit(3)
    lines = [ln for ln in out.stdout.splitlines() if ln.strip()]
    if not lines:
        print("session-count: fetch returned an empty payload", file=sys.stderr)
        sys.exit(3)
    try:
        return json.loads(lines[0])
    except json.JSONDecodeError as e:
        print(f"session-count: unparseable payload: {e}", file=sys.stderr)
        sys.exit(3)


def _server_error(payload):
    """The server's error shape: {"_tag": ..., "message": ...}."""
    if isinstance(payload, dict) and "_tag" in payload:
        return f"{payload.get('_tag')}: {payload.get('message')}"
    return None


def _fetch_activity_payload():
    payload = _agent_json(f"curl -s {BASE}/api/session-activity")
    err = _server_error(payload)
    if err:
        print(f"session-count: session-activity request failed: {err}", file=sys.stderr)
        sys.exit(3)
    return payload


def _fetch_list_page(cursor):
    """One page of the session list: (items, next_cursor_or_None).

    A server error payload is an enumeration failure (exit 3) with the
    server's own message, so the next limit/shape change is diagnosable
    from the conductor's report instead of reading as a bare stop.
    """
    url = f"{BASE}/api/session?limit={PAGE_LIMIT}"
    if cursor:
        url += "&cursor=" + urllib.parse.quote(cursor, safe="")
    payload = _agent_json(f"curl -s '{url}'")
    err = _server_error(payload)
    if err:
        print(f"session-count: session list request failed: {err}", file=sys.stderr)
        sys.exit(3)
    if isinstance(payload, list):
        return payload, None
    if isinstance(payload, dict) and isinstance(payload.get("data"), list):
        nxt = None
        cur = payload.get("cursor")
        if isinstance(cur, dict):
            cand = cur.get("next")
            if isinstance(cand, str) and cand:
                nxt = cand
        return payload["data"], nxt
    print("session-count: session list payload has no 'data' array", file=sys.stderr)
    sys.exit(3)


def fetch_live():
    activity_payload = _fetch_activity_payload()
    activity_ids = set(((activity_payload or {}).get("sessions") or {}).keys())

    items = []
    seen_ids = set()
    cursor = None
    for _ in range(MAX_PAGES):
        page_items, cursor = _fetch_list_page(cursor)
        for s in page_items:
            sid = s.get("id") if isinstance(s, dict) else None
            if sid is not None:
                if sid in seen_ids:
                    continue
                seen_ids.add(sid)
            items.append(s)
        if cursor is None or not page_items:
            break
        # The list is newest-first and only classifies activity ids;
        # once every activity id has a list record, older pages add
        # nothing to the tally.
        if activity_ids and activity_ids <= seen_ids:
            break
    return {"data": items}, activity_payload


def load_file(path):
    with open(path) as f:
        return json.load(f)


def tally(list_payload, activity_payload):
    if isinstance(list_payload, list):
        items = list_payload
    elif isinstance(list_payload, dict):
        err = _server_error(list_payload)
        if err:
            print(
                f"session-count: session list request failed: {err}",
                file=sys.stderr,
            )
            sys.exit(3)
        items = list_payload.get("data")
        if not isinstance(items, list):
            items = None
    else:
        items = None
    if items is None:
        print("session-count: session list payload has no 'data' array", file=sys.stderr)
        sys.exit(3)
    if not isinstance(activity_payload, dict):
        activity_payload = {}
    activity_sessions = activity_payload.get("sessions")
    if not isinstance(activity_sessions, dict) or not activity_sessions:
        print(
            "session-count: session-activity payload has no sessions map "
            "(the enumeration itself failed)",
            file=sys.stderr,
        )
        sys.exit(3)
    # Population = the activity map (the live/recent window the API
    # tracks). The /api/session list is full history (1000+ records of
    # long-dead sessions with no outcome field) — classifying it raw
    # was the 2026-10-30 failure in a new costume. List records only
    # supply parentID / time.archived / outcome for activity ids.
    by_id = {s.get("id"): s for s in items if isinstance(s, dict)}
    archived = finished = subs = unrecorded = 0
    unfinished = []
    for sid in activity_sessions:
        s = by_id.get(sid)
        if s is None:
            unrecorded += 1
            continue
        if s.get("parentID"):
            subs += 1
            continue
        if (s.get("time") or {}).get("archived"):
            archived += 1
            continue
        if s.get("outcome"):
            finished += 1
            continue
        unfinished.append({"id": sid, "title": s.get("title")})
    return {
        "cap": CAP,
        "raw_listed": len(activity_sessions),
        "archived": archived,
        "finished": finished,
        "subsessions": subs,
        "unrecorded": unrecorded,
        "unfinished_roots": len(unfinished),
        "unfinished": unfinished,
    }


def main():
    ap = argparse.ArgumentParser(description="Fleet session-cap tally (Drew's counting rule).")
    ap.add_argument("--list", dest="list_file", help="session list payload file (skip live fetch)")
    ap.add_argument("--activity", dest="activity_file", help="session-activity payload file")
    ap.add_argument("--json", action="store_true", help="print the tally as JSON after the capacity line")
    args = ap.parse_args()

    if args.list_file:
        list_payload = load_file(args.list_file)
        activity_payload = load_file(args.activity_file) if args.activity_file else {}
    else:
        list_payload, activity_payload = fetch_live()

    r = tally(list_payload, activity_payload)
    equation = (
        f"archived {r['archived']} + finished {r['finished']} + "
        f"subsessions {r['subsessions']} + unfinished {r['unfinished_roots']}"
    )
    if r["unrecorded"]:
        equation += f" + unrecorded {r['unrecorded']}"
    print(
        f"unfinished roots {r['unfinished_roots']} / {r['cap']} "
        f"(raw listed {r['raw_listed']} = {equation})"
    )
    for u in r["unfinished"]:
        print(f"UNFIN {u['id']} {u.get('title') or ''}".rstrip())
    if r["unrecorded"]:
        print(
            f"NOTE {r['unrecorded']} activity sessions have no record in the "
            "session list window; they are counted as neither finished nor "
            "unfinished — treat the unfinished count as a lower bound."
        )
    if args.json:
        print(json.dumps(r, indent=2))


if __name__ == "__main__":
    main()
