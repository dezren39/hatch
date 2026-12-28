# CI investigation + fix: mcpx e2e suite red on main (issue #8457)

## State from triage (task 15290, 2026-11-14; note on #8457)

The suite (`go test ./internal/e2e/ -count=1` in pkgs/mcpx) was verified red on 2026-11-11 main with 4 failures. Code-state classification done 2026-11-14 (local test execution was blocked by a laptop-tunnel outage; re-runs are step 1 here):

1. **Envguard — REAL, still present.** `script.checkOnError` / `MCPX_SCRIPT_CHECK_ON_ERROR` is registered (`internal/settings/registry.go`, `internal/settings/effect.go`) but appears in neither table in `internal/e2e/envguard_test.go`. Tests: `TestEffectProbeDeclarationsMatchTheProbesThatExist`, `TestEveryRegistryVariableIsHarnessSetOrSafe`. Fix per the test's own instruction (envguard_test.go:301): add the variable to `harnessSetMCPX` if the harness must set it, else `safeMCPX` (decide by whether the harness needs to control check-on-error behaviour in e2e; default-governs ⇒ safeMCPX).
2. **Generated-command route — route registered; re-run to classify.** `internal/daemon/server.go` registers `DELETE /v1/authz/decisions` → `handleAuthzDecisionsClear`; `internal/api/ops.go` declares `authz_decisions_clear`. Re-run `TestEveryGeneratedCommandReachesItsRoute` isolated: if green, failure 2 is already fixed (say so on #8457 with the run evidence); if red, the refusal is in the generated command's auth/wiring — trace and fix.
3. **`TestDepsSourceNoneDropsTheManifestLayer` — unclassified.** Isolated re-run; classify real-vs-environment with evidence; fix if real.
4. **`TestATaskCanBeCancelled` — unclassified.** Isolated re-run (repeat ×3 if it passes once — timing suspicion); classify; fix if real.

## Acceptance (issue #8457)

- [ ] Each of the 4 failures classified (real defect vs environment) with evidence recorded on #8457.
- [ ] Real defects fixed; `go test ./internal/e2e/ -count=1` green on main (full run, not only isolated) — or, for any failure proven environment-only, a documented reproducible local-run note on #8457 instead.
- [ ] PR(s) reference #8457. The green run re-arms the #1978 feature-coverage guard, which only evaluates on green.

## Environment notes

- Go tests in pkgs/mcpx on the laptop; the full e2e run took ~1375s in 2026-11-11's baseline — budget for it, run isolated tests first.
- If the laptop tunnel is in a 502 window, wait it out rather than working around it from the sandbox.
