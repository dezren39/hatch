agent-note:v1
state: triaged (no new work — owned by design #3068 Phase 2; verdict re-confirmed)
queue: repo-health-code-pilot
task: 8612 (triage, worker repo-worker-code, lane c29174f1-48e0-4b13-b4ff-9b73ab67e9ab)
by: openchamber-scheduled-lane
at: 2026-11-03T17:20Z
link: design #3068 (Phase 2 — parsed files & upstream responses in tools)

Third loop-back coverage triage. Substantive triage was done by task 3981 (2026-11-01) and re-confirmed by task 7981 (2026-11-03 13:48Z); this pass re-ran the matrix so the verdict is not stale evidence, then fixed the routing state that kept re-queueing it.

**Re-verified this run on current `main` `22892c316`** (`bin/sync-models.mjs` md5 `f1d1ea88` — changed again since 13:48Z). Verbatim extraction of `parseJsonc` / `parseJsoncTree` / `setJsoncPath` / `removeJsoncPath` from the real module, same method as `bin/sync-models.test.mjs`:

- CONTROL set well-formed → OK; CONTROL remove well-formed → OK.
- `setJsoncPath` with `"google": "oops"` → `TypeError: Cannot read properties of undefined (reading 'find')`
- `setJsoncPath` with `"google": [1, 2]` → same unnamed TypeError
- `setJsoncPath` with `"models": "oops"` → same unnamed TypeError
- `removeJsoncPath` through a scalar intermediate → same unnamed TypeError
- `run()`-level, no `provider` key → `TypeError: Cannot read properties of undefined (reading 'openai-codex')`
- `run()`-level, scalar `models` surviving `prov.models = prov.models || {}` (:541) → `TypeError: Cannot create property 'm1' on string 'oops'`

So the defect is present exactly as filed; the file has moved three times since the original probe and the shape guards still have not landed. No open or merged PR implements it (`gh pr list --search 2832` → nothing).

**Routing — nothing to enqueue.** Design #3068 is open and still lists #2832 in Phase 2; its adoption note on this issue forbids re-filing, re-scoping or splitting. The per-site treatment decision (fail-fast named error vs skip-and-warn) stays with Phase 2, per the design rule "validate the shape you deref at the boundary".

**Label sync (the part that was wrong):** the issue carried `queue/queued` — a standalone fleet work order — even though a design owns it, so every loop-back coverage pass saw "open issue, no live task" and minted another no-op triage (tasks 3981, 7981, 8612). This pass removed `queue/queued`, `status/needs-triage`, `work/*`, `queue/claimed` and `status/in-progress`, and set `status/waiting-dependency` (#3068 Phase 2) so the work order lives with the design, not here. When Phase 2 lands the fix, `status/waiting-dependency` clears and the issue closes with the design's acceptance.

**Process note for the join (unchanged, still worth fixing):** design-adopted origins should be excluded from the coverage join or carry a live "owned by design" task; until then, `status/waiting-dependency` is the marker that this issue is not waiting on a queue worker.
