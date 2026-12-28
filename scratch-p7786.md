# Implement #5683 step 5: intranet-mode gating, 2FA step-up, org-escrowed credential proxying (issue #7786)

## State (verified 2026-11-14, task 15266 triage)

Design: `doc/2026-11-08_design_id5683.md` §6 (boundary §6.1, gating §6.2, step-up §6.3, escrow §6.4, degraded/break-glass §6.5). Design ticket #5879 was closed 2026-11-14 as settled by that record. Substrate is IN on main: steps 2–4 closed (#7782 declaration record, #7783 evidence assurance, #7784 IP evidence, #7785 sanctions model) and surface wiring #7787 closed; code: `pkgs/id/crates/id-core/src/boundary.rs` (CapabilityKind::Network exists), `boundary_surfaces.rs` (FrameworkOutcome adapter + §8 logging), `residency.rs` (`evaluate()`, Plane::Transport).

NOT implemented (no code on main): network-identity predicate evaluation for the Network capability, step-up window state, escrow assertion proxying + audit, break-glass.

## Work (issue #7786 scope, strongest-first)

1. **Network boundary predicates:** evaluate the declared mechanisms — mTLS client identity / org IdP assertion (strong), VPN/overlay membership (medium), source IP ranges (weak) — as typed predicate results through the existing shared FrameworkOutcome adapter; NOT as residency.rs placement hops (record §6.2). The declaration names which mechanisms satisfy the boundary at which enforcement points; nothing is auto-selected/upgraded.
2. **Generic-activity gating:** for an enabled intranet declaration, connections outside the boundary cannot perform ordinary user activity, composed via `evaluate()` / Plane::Transport with any co-crossed residency predicate through the same adapter. An enabled declaration MUST explicitly select its degraded-mode outcome (boundary/IdP/VPN unreachable); a missing outcome makes the declaration invalid (record §6.5) — for generic activity the selected outcome in this step's reference configuration is fail-closed per the issue scope.
3. **2FA step-up points:** declaration enumerates step-up events (new network, privilege escalation, admin actions); a step-up grants a bounded window whose duration the declaration states (default short, e.g. 15 min); expiry forces re-step-up at the next privileged action; step-ups are logged. No event or duration is implied by enabling the boundary alone.
4. **Org-escrowed credential proxying:** proxy assertions ("member of group G", "residency attested", "identity verified"), not raw values, wherever an assertion suffices. Every proxy use writes an audit record (claim kind, assurance level, issuer, recipient, declaration version, opaque assertion reference — never raw values). User-visible sharing view data (what claim kinds/levels, with whom, when). Revocation (un-escrow) removes the assertion and forces re-evaluation. Consent invariant (record §6.4/§11): the consent model must be explicitly selected in the declaration before any escrow/proxy use; missing consent configuration authorizes nothing.
5. **Break-glass:** separate opt-in capability with a named role; use is logged loudly and surfaced to admins; a human action only, never an automatic fallback.

## Acceptance (issue #7786, verbatim oracles)

- [ ] Property test: with the boundary unreachable and no break-glass, generic activity is never allowed.
- [ ] Step-up window expiry forces re-step-up on the next privileged action (test).
- [ ] Every proxy use and every break-glass use produces an audit record (test).
- [ ] Cargo tests for id-core green (repo gate); declaration with a missing degraded-mode outcome is rejected as invalid (test).
- [ ] PR references #7786; cross-links: parent #5683, design ticket #5879 (closed, settled by the record), siblings #7782–#7785, #7787 (all closed).

## Out of scope

Surface wiring beyond what #7787 already landed; residency/sanctions/evidence behaviour changes; any change to the record's settled decisions (flag on #7786 instead of forking).
