# Content ledger reconciliation — 2026-11-26 23:00–24:00 UTC

Scope: `developing-today/code`, the busiest ledger hour currently available
(the ledger starts at 2026-11-24T01:58:37Z). This is a bounded verification
slice of developing-today/code#2227's acceptance criterion to compare a busy
hour against GitHub's actual creation events. It does not claim the ledger
matches yet; the discrepancy is the result and gives the next slice a
measurable target.

## Reproduce

From this checkout, with read access to GitHub and the laptop's local ledger:

```bash
python3 -I tools/content-throttle/verify_ledger_hour.py \
  --repo developing-today/code \
  --start 2026-11-26T23:00:00Z \
  --end 2026-11-27T00:00:00Z \
  --ledger ~/.local/state/fleet/content-ledger.sqlite
```

Oracle: GitHub REST list endpoints filtered by `created_at` in the half-open
UTC interval, compared with finalized `created` + `verified_existing` rows in
the same repo and interval. The issues endpoint includes both issues and PRs;
the comments endpoint includes issue and PR comments. Review comments are
compared separately. A difference returns exit 1; that is an unreconciled
result, not a successful verification.

## Result

Ran 2026-11-29 with `gh api --paginate` and the ledger in read-only mode:

```text
objects(issue+pr)    github=42   ledger_completed=17   ledger_failed=2
comments(issue+pr)   github=598  ledger_completed=438  ledger_failed=2
review_comments      github=0    ledger_completed=0    ledger_failed=0

UNRECONCILED:
  - objects(issue+pr): GitHub=42, ledger completed=17, ledger failed=2
  - comments(issue+pr): GitHub=598, ledger completed=438, ledger failed=2
```

GitHub reported 640 content objects/comments; the ledger finalized 455
matching successful rows and recorded 4 failed attempts. The unmatched
success-count gap is **185 events**: 25 issue/PR objects and 160 comments.
This is evidence that at least one producer or another source of creation
traffic bypassed this host's ledger in this hour; it does not identify which
path or actor. Review comments matched at zero. The 4 failed attempts are
reported separately and are not counted as successful ledger creations.

The initial design's 2026-10-28 22:00Z peak cannot be used for a ledger
reconciliation: this local ledger has no rows before 2026-11-24. Do not claim
the historical 511-event peak was checked against the new ledger.

## Next slice

After this PR, `python3 -I tools/content-throttle/verify_ledger_hour.py ...`
can reproduce the event-count comparison for any UTC hour. The next slice is
to identify and route the 185-event gap through the shared create choke point,
then rerun this exact command and require exit 0. Keep the throttle in warn
mode until the documented warn-only week is complete and reviewed; the mode
reported `warn` since 2026-11-23T18:18:43Z on this run.
