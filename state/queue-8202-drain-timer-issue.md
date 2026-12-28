## Summary

`github-backup-drain.timer` has scheduled no run since **2026-11-01 22:07:10 CST** (last trigger) and now reports `NextElapseUSecMonotonic=infinity`, `Trigger: n/a`, `Active: active (elapsed)`. The webhook drain (the 5-minute path that fetches repos named in App deliveries) has therefore been dead for ~2 days. Daily fetch + weekly reconcile still run, so mirrors stay roughly current, but the freshness floor the App exists for is unproven in practice.

The stop lines up exactly with the home-manager migration in #3720: the units are now symlinks into `/nix/store/n06vi4x7…-home-manager-files/`, linked `Nov 1 22:09`, and the timer was (re)activated `Nov 1 22:16` — after which it never fired.

## Why it wedges

`infra/github-backup/systemd/github-backup-drain.timer` is monotonic-only:

```ini
[Timer]
OnBootSec=3min
OnUnitActiveSec=5min
Persistent=true
```

`OnUnitActiveSec=` anchors to the *triggered service's* last activation. When the timer is restarted by a home-manager switch while `github-backup-drain.service` is inactive and `OnBootSec` is already in the past, there is no anchor to compute a next elapse from, so systemd schedules nothing (`infinity`). `Persistent=true` only applies to `OnCalendar=` timers, so it does not rescue this.

For contrast, `github-backup-fetch.timer` and `github-backup-reconcile.timer` use `OnCalendar=` and are still firing (fetch 2026-11-03 00:09, reconcile 2026-11-02 00:02).

## Evidence (laptop, 2026-11-03 ~15:52Z)

```
$ systemctl --user show github-backup-drain.timer -p NextElapseUSecRealtime -p NextElapseUSecMonotonic -p LastTriggerUSec -p Result
NextElapseUSecRealtime=
NextElapseUSecMonotonic=infinity
LastTriggerUSec=Sun 2026-11-01 22:07:10 CST
Result=success

$ systemctl --user status github-backup-drain.timer
Active: active (elapsed) since Sun 2026-11-01 22:16:12 CST; 1 day 11h ago
Trigger: n/a

$ journalctl --user -u github-backup-drain.service
-- No entries --
```

Timers themselves are `active`; this is not a disabled/masked unit.

## Fix

Replace the monotonic anchor with a calendar schedule so every timer activation has a next elapse, e.g.:

```ini
[Timer]
OnCalendar=*:0/5
OnBootSec=3min
Persistent=true
```

(`OnCalendar=*:0/5` alone is sufficient; keep `OnBootSec` only if the first-run delay matters.) Then `systemctl --user daemon-reload && systemctl --user restart github-backup-drain.timer` (or the flake switch that installs it) and confirm `NextElapseUSecRealtime` is set and one drain tick completes.

Worth adding to `infra/github-backup/tests` or the runbook's verification section: assert every github-backup timer has a finite next elapse, so a flake-driven timer reload cannot silently kill the webhook path again.

## Relations

- Parent umbrella: #3215 (rollout checklist item "end-to-end webhook proof" — proven at creation, but the standing path has been dead since Nov 1)
- Regression source: #3720 (fold script-installed laptop user units into the flake)
