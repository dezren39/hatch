#!/usr/bin/env python3
"""Reconcile one repo-hour of GitHub creations against the shared ledger.

Slice: developing-today/code#2227, verify-by-read reconciliation. GitHub's
issue API lists issues and PRs together; issue comments and pull-request
review comments have separate endpoints. This read-only command compares
those counts with finalized ledger rows and reports every mismatch.

The 2026-11-26 23:00Z hour is a recorded busy-hour example. A mismatch is an
important result, not a command failure: exit 1 means evidence is incomplete.

Usage:
  python3 verify_ledger_hour.py --repo developing-today/code \
      --start 2026-11-26T23:00:00Z --end 2026-11-27T00:00:00Z \
      --ledger ~/.local/state/fleet/content-ledger.sqlite

Exit codes: 0 counts reconcile; 1 API/ledger error or unreconciled counts;
2 usage or invalid time range. GitHub auth is inherited from gh.
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import sqlite3
import subprocess
import sys
from collections import Counter
from datetime import timezone


class ReconcileError(RuntimeError):
    """A needed GitHub or ledger read failed."""


def github_counts(repo: str, start: str, end: str) -> Counter:
    """Count GitHub creation events in [start, end), by comparable kind."""
    endpoints = (
        ("objects", f"repos/{repo}/issues?state=all&since={start}&per_page=100"),
        ("issue_comment", f"repos/{repo}/issues/comments?since={start}&per_page=100"),
        ("review", f"repos/{repo}/pulls/comments?since={start}&per_page=100"),
    )
    counts: Counter = Counter()
    for endpoint_kind, endpoint in endpoints:
        if endpoint_kind == "objects":
            expr = (f'.[] | select(.created_at >= "{start}" and '
                    f'.created_at < "{end}") | if has("pull_request") '
                    f'then "pr" else "issue" end')
        else:
            expr = (f'.[] | select(.created_at >= "{start}" and '
                    f'.created_at < "{end}") | "{endpoint_kind}"')
        result = subprocess.run(
            ["gh", "api", "--paginate", "--jq", expr, endpoint],
            text=True, capture_output=True, check=False)
        if result.returncode != 0:
            raise ReconcileError(
                f"GitHub query for {endpoint_kind} failed: "
                f"{(result.stderr or result.stdout).strip()}")
        for kind in result.stdout.splitlines():
            if kind.strip():
                counts[kind.strip()] += 1
    return counts


def ledger_counts(path: str, repo: str, start: str, end: str) -> Counter:
    """Read row counts from the named repo and half-open time interval."""
    try:
        conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
        try:
            rows = conn.execute(
                "SELECT kind, outcome, COUNT(*) FROM events "
                "WHERE repo=? AND ts_utc>=? AND ts_utc<? "
                "GROUP BY kind, outcome",
                (repo, start, end),
            ).fetchall()
        finally:
            conn.close()
    except sqlite3.Error as e:
        raise ReconcileError(f"cannot read ledger {path}: {e}") from e
    result: Counter = Counter()
    for kind, outcome, count in rows:
        result[f"{kind}:{outcome}"] = count
    return result


def reconcile(repo: str, start: str, end: str, path: str) -> int:
    actual = github_counts(repo, start, end)
    ledger = ledger_counts(path, repo, start, end)
    mismatches = []
    comparisons = (
        ("objects(issue+pr)", actual["issue"] + actual["pr"],
         (ledger["issue:created"] + ledger["issue:verified_existing"]
          + ledger["pr:created"] + ledger["pr:verified_existing"]),
         ledger["issue:failed"] + ledger["pr:failed"]),
        ("comments(issue+pr)", actual["issue_comment"],
         (ledger["issue_comment:created"]
          + ledger["issue_comment:verified_existing"]
          + ledger["pr_comment:created"]
          + ledger["pr_comment:verified_existing"]),
         ledger["issue_comment:failed"] + ledger["pr_comment:failed"]),
        ("review_comments", actual["review"],
         ledger["review:created"] + ledger["review:verified_existing"],
         ledger["review:failed"]),
    )
    for label, github, completed, failed in comparisons:
        print(f"{label:20} github={github:<4} ledger_completed={completed:<4} "
              f"ledger_failed={failed}")
        if github != completed:
            mismatches.append(
                f"{label}: GitHub={github}, ledger completed={completed}, "
                f"ledger failed={failed}")
    if mismatches:
        print("\nUNRECONCILED:")
        for mismatch in mismatches:
            print(f"  - {mismatch}")
        return 1
    print(f"\nRECONCILED for {repo} over [{start}, {end})")
    return 0


def parse_args(argv: list[str] | None = None):
    parser = argparse.ArgumentParser(
        description=__doc__, allow_abbrev=False,
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--start", required=True)
    parser.add_argument("--end", required=True)
    parser.add_argument("--ledger", required=True)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        start = dt.datetime.fromisoformat(args.start.replace("Z", "+00:00"))
        end = dt.datetime.fromisoformat(args.end.replace("Z", "+00:00"))
    except ValueError as e:
        print(f"verify-ledger-hour: invalid ISO-8601 time: {e}", file=sys.stderr)
        return 2
    if start.tzinfo is None or end.tzinfo is None or start >= end:
        print("verify-ledger-hour: start/end must be timezone-aware and start < end",
              file=sys.stderr)
        return 2
    start_utc = start.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    end_utc = end.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    try:
        return reconcile(args.repo, start_utc, end_utc,
                         os.path.expanduser(args.ledger))
    except ReconcileError as e:
        print(f"verify-ledger-hour: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
