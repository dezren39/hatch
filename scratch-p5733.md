# Implement the Jaccard rescore half of the #5733 design note (Atlas search)

## Where this comes from

Issue #5733's design note is DONE (task 10487, 2026-11-05; the note is a comment on #5733 and is normative here — read it in full before starting). The design has two halves:

- **Rescore** (note §1, §2, §4) — THIS task.
- **Ingest dedup** (note §3) — NOT this task: it lands as the dedup stage of the #6057 staging-shard ingest gate (the note mandates one shared implementation). Do not build a second dedup path here.

SPLADE is excluded (owned by #5741, closed).

## Work

Implement per the note, exactly:

1. **Shared normalizer** (`atlas-normalize`, note §1): NFKC → lowercase → boilerplate strip → whitespace collapse → tokenize; `normalizer_version` (starts 1) stamped on every stored shingle set. One implementation, used by ingest and query paths.
2. **Shingle storage at ingest:** word 5-shingles, xxHash64, deduplicated sorted u64 set stored per chunk alongside its embedding (~0.5–1 KB typical, ≤2 KB worst case per the note's budget).
3. **Query-side rescore:** over the top-100 RRF candidate union only; retrieval itself unchanged. Formula per note §2: near-exact tier `J ≥ 0.60 → final = 1.0 + J`; standard tier `final = 0.85 × rrf_norm + 0.15 × J`; tie-break by J, then rrf_norm, then chunk id. Version-mismatched candidates get J = 0 and are flagged for re-shingling.
4. **Wire the existing placeholder flags:** `--jaccard_depth` / `--jaccard_threshold` already exist in the atlas-search CLI marked "unsupported unless 0" — make them live (depth = candidate-union size for rescoring, default 100; threshold = the near-exact tier bar, default 0.60), keeping 0 = rescore disabled for A/B runs.
5. **Eval gate (note §4) — the ship decision:** build the frozen held-out set (≥200 queries: ≥50 near-exact with known source chunks + general subset with human-labelled relevance; frozen before tuning), compare retrieval-only vs retrieval+rescore on identical candidate unions. Ship the rescore default-on only if the note's bar is met (near-exact MRR@10 +≥0.10 or top-1 +≥10 pts, general nDCG@10 regression ≤0.01); otherwise tune α/threshold once on a dev split and re-run; if it still fails, land the code default-off and record the negative result on #5733 — a failed bar is a valid outcome, not a failed task.

## Acceptance

- [ ] cargo tests green (repo gate); normalizer + shingle + rescore unit tests covering: version-mismatch handling, near-exact tier ordering, tie-break determinism, depth=0 disabling rescore.
- [ ] Shingle sets land in the ingest path with `normalizer_version`; re-ingesting an existing corpus backfills lazily per the note.
- [ ] Eval report (set construction, both arms' metrics, bar verdict) posted as an agent note on #5733; the default-on/default-off decision follows the bar, not preference.
- [ ] No dedup code in this task (that is #6057's stage); if the rescore work discovers it needs the dedup edge schema, stop and note it on #5733 rather than building it here.

## Pointers

- Design note: comment on issue #5733 (task 10487, 2026-11-05) — normative for formulas, thresholds, and the eval bar.
- Code: `pkgs/atlas-search` (CLI placeholders at crates/atlas-search/src/main.rs: `--jaccard_depth`, `--jaccard_threshold`).
- Related: #6057 (ingest gate; dedup venue), #6026 (closed; lineage boundary), #5741 (closed; SPLADE).
