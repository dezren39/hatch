# Design pass: currency backend port + invariant test suite contract (issue #5823, parent #5676)

## Settled context (do NOT re-decide)

Parent #5676 fixes the staged path (Stage A Redis hot store → Stage B multi-Turso → Stage C TigerBeetle), the governing principles (no backend concept leaks into the user-facing API; double-entry invariants are backend-independent; swap-don't-rewrite via a port), the interfaces that must not change across stages (transfer API with idempotency key, balance/history queries, hold/capture/release if supported; #2063 conversion integration; #2290 RateAuthorisation attached to every converted transfer; posting events), and the correctness programme (one invariant suite run against EVERY adapter; property/model-based testing vs an in-memory reference ledger; reconciliation checker; per-stage load envelopes). Currencies v1 is designed (#2043, closed) and implemented (#5522, closed). Sibling stage designs: #5824 Stage A (closed), #5825 autoscaling, #5826 Stage B, #5827 Stage C, #5828 conversion/RateAuthorisation, #5829 verification programme (closed).

## Local idiom to follow (verified 2026-11-14)

The codebase already has the port pattern: `pkgs/id/crates/id-store/src/store_traits.rs` defines `EventStoreBackend` (trait, Send+Sync) and `pkgs/id/crates/id-store/tests/store_traits.rs` carries shared contract tests implementations must pass. The currency port record should adopt the same shape — a trait in the appropriate crate plus a shared conformance suite any adapter runs — rather than inventing a new mechanism. First step of the pass: survey where v1 currency state actually lives today (registry/factory/gateway work #2317–#2321, #2062 control plane) so the port is drawn around the real seams, not the imagined ones.

## Deliverable

A design record — a `doc/` file linked from #5823, or the full record as an agent-note comment on #5823 (task-10487 pattern) — settling:

1. **The port surface:** the exact operation set a currency backend must implement (create transfer with idempotency key; balance query; history query; hold/capture/release — included or explicitly excluded with reason; conversion multi-leg posting as one atomic unit; authorisation record attachment), each operation's failure semantics (which failures are retryable, what idempotent replay returns), and what is deliberately NOT in the port (backend-specific tuning, stage-specific storage layout).
2. **The invariant suite contract:** the named test list an adapter must pass to be called a currency backend — balanced postings; atomicity under injected crashes at each posting step; idempotent retries (same key, same result, no double-post); concurrent-transfer races on one account; no lost committed transfers across store loss/restart; model-based random transfer sequences checked against the reference ledger — plus how the suite is packaged so Stages A/B/C adapters all run the identical suite (the #5829 programme is the consumer; do not re-decide its verdicts).
3. **Stage-mapping notes:** how each stage's known hard part surfaces through the port without leaking — Stage A write-through/reconciliation with the regular store; Stage B cross-DB transfers (two-phase/saga) behind the same atomic-posting operation; Stage C TigerBeetle pending/post/void mapping. (Detailed stage designs live in #5824/#5826/#5827 — this record defines the contract they conform to, and flags any point where a stage cannot honour it.)
4. Rejected alternatives (e.g. port per stage, async-only port, events-only port) with reasons, and the invariants implementation must hold, per the filing's decision-record requirement.

## Acceptance

- [ ] Record exists and is linked from #5823; port surface + failure semantics + invariant suite list are concrete enough to implement Stage A's adapter against without further design decisions.
- [ ] No parent (#5676) decision is re-decided; conflicts with #5824/#5826/#5827/#5828 designs are flagged on #5823 explicitly.
- [ ] No implementation code in this task; implementation slices, if any, filed/linked as separate issues from #5823.
