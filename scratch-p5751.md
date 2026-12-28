# Design pass: generic invite delegation (issue #5751)

## Settled model (Drew, 2026-11-04 — do NOT re-decide)

Issue #5751's body is the ruling: anonymous public program sessions are the norm (an iroh ID/IRID is the minimum identity, always); BOTH public-by-default and invite-gating get built, gating being a world/group property; an invite is a signed, self-contained delegation object (target = world OR group, inviter IRID + authority source, terms = uses/expiry/role constraints); one object in three carriers (iroh ticket primary, plain URL, ID protocol URL); redemption is journaled as an action delegated from the inviter; one-time tickets self-invalidate; bearer <redacted> are scoped, expiring, use-counted, revocable (revocation kills future redemptions, not existing memberships); verification is offline-capable against the inviter's key + authority chain; invite power comes from open delegation or moderator grant, is itself a scope (#835), and an inviter can never grant more than their own authority (chain rules per #5684). Non-goals: no zero-identity joins, no central invite registry.

## Deliverable

A design record — a `doc/` file (`doc/<YYYY-MM-DD>_design_id5751_invite_delegation.md`) linked from issue #5751, or the full record as an agent-note comment on #5751 (the task-10487 pattern) — settling the body's four open questions with chosen shapes, rejected alternatives, and implementation invariants:

1. **Ticket encoding:** postcard per #5674's wire-format work; the size budget for a ticket that must survive being pasted into chat; what the three carriers each carry and how the identical delegation object is recovered from each.
2. **Delegation depth:** whether a redeemer can re-invite, and chain-length caps under open delegation vs moderator grant (bounded by the inviter's own authority, per #5684's chain rules).
3. **Link leakage:** mitigations beyond rotation UX + per-link join auditing (the body asks "anything stronger?" — answer it, including if the answer is no-and-why).
4. **Group-fronted worlds added after redemption:** live set vs snapshot-at-join — evaluate the body's recommendation (live set, with #5675 per-world sensitivity filters applying) and record the decision + its revocation/visibility consequences.

Plus: the invite object's field-level shape (fields, signatures, version), the redemption journal record's shape (provenance fields), and how invite-power scopes map onto #835's scope bits.

## Acceptance

- [ ] Record exists and is linked from #5751; all four open questions answered with a chosen shape + rejected alternatives; invariants listed for implementation.
- [ ] No settled point from the body is re-decided; any point where the design would change a #5684/#835 decision is flagged explicitly on #5751 rather than silently forked.
- [ ] Implementation is NOT part of this task; if the design splits into implementation slices, file/link them from #5751 as separate issues.

## Pointers

- Issue #5751 body (the ruling + open questions). Cross-links: #2146 (program sessions/routing), #5684 (identity/login/delegation model), #835 (scope bits + session-frame wiring), #5675 (discovery; per-world sensitivity filters), #5674 (wire format / postcard).
- Sibling design records for shape: `doc/2026-11-08_design_id5683.md`, `doc/2026-11-09_design_id5876_residency_evidence_model.md`, `doc/2026-11-10_design_id5881_stepup_escrow.md`.
