# Fix #5860: validate SECRETS_BROKER_TTL_S at secrets-broker startup

## Bug (verified on current main, 2026-11-14)

`pkgs/fleet/crates/fleet-queue/src/secrets_broker.rs` (line ~599) parses the refresh TTL with no validation and a silent fallback:

```rust
let ttl_s: u64 = std::env::var("SECRETS_BROKER_TTL_S")
    .ok()
    .and_then(|v| v.parse().ok())
    .unwrap_or(900);
```

The background refresh loop sleeps `Duration::from_secs(ttl_s)` between full vault refreshes (each refresh = one `bws secret list` + one `bws secret get` per secret). `SECRETS_BROKER_TTL_S=0` therefore spins at ~110 full vault refreshes/sec indefinitely (measured in #5860 with a stub-bws harness: 882 bws calls in 4s). An unparseable value (e.g. `60s`, negative) silently becomes 900 with no warning.

## Fix

Per issue #5860's acceptance criteria:

1. Extract a pure TTL parse/validate helper and pin it with unit tests: unset → 900; valid value → that value; zero / below the stated minimum → the chosen behaviour; garbage → default + warning path.
2. Zero and pathologically small TTLs: either refuse at startup with a clear error naming the variable and the offending value, or clamp to a stated sane minimum with a loud log line. Pick one and pin it with the test. (Sibling precedent: atlas-search `validate_limits`, #5630, validates numeric limits at startup — refusal matches the codebase's existing posture; either is acceptable if pinned and loud.)
3. Unparseable value: emit a visible warning (log or stderr) naming the value and the 900s default being used — never silent.
4. Re-probe with the stub-`bws` harness pattern from #5860 (stub counts invocations): at the minimum accepted TTL, refresh cycles in a fixed window match the configured rate — no spin. Record the probe numbers in the PR / completion note.

## Acceptance

- [ ] `cargo test -p fleet-queue` green including the new TTL helper tests (all four cases above).
- [ ] Startup behaviour for `TTL_S=0` demonstrated (refusal error text or clamp log line) in the PR description.
- [ ] Garbage value produces the warning naming value + default.
- [ ] Re-probe numbers recorded; no spin at minimum TTL.
- [ ] No change to refresh semantics otherwise (stale-while-revalidate, per-secret failure isolation, 8-way fetch pool all untouched).
