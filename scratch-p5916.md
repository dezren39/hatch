# Design pass: build-time defaults file for id network defaults (issue #5916)

Issue #5916 carries Drew's requirement verbatim (peer-discovery plan review, 2026-03-23): an optional JSON file at build time that populates the network defaults so the built binary is equivalent to the hardcoded-const build; a build flag to replace instead of append; serve-launch flags can add values on top; a flag to skip defaults entirely. Two of the confirmed trio already landed (`--no-gossip`, mDNS lookup); this file did not.

## Verified current state (2026-11-14, supersedes the issue's 2026-11-04 snapshot where noted)

- `DEFAULT_TOPIC` / `DEFAULT_TOPIC_SECRET` are `pub const` in `pkgs/id/crates/id-core/src/discovery.rs` (line ~54), consumed as a pair by `resolve_config` (#4756 is the pairing-bug lesson: the pair must keep resolving as a pair).
- A `build.rs` now exists at `pkgs/id/build.rs`, but it serves the root `id` package's frontend-asset setup only (#7152) — `id-core`, where the network constants live, still has no build script, and no defaults-file mechanism exists anywhere in the tree. The design must decide explicitly whether the defaults mechanism lives in id-core (new build.rs there), reuses/extends the root build.rs, or avoids build scripts entirely — do not assume the issue's "no build.rs" premise.

## Deliverable

A design record — a `doc/` file linked from #5916, or the full record as an agent-note comment on #5916 (task-10487 pattern) — settling, per the issue's §1–5 and open questions:

1. **File format + contents:** the JSON shape; the v1 scope decision (topic/secret only vs the full network set — relays, DNS/discovery endpoints, gossip default — with the audit list of hardcoded network defaults the design actually found); the equivalence property (file-built binary's effective defaults ≡ const-built) and how it is tested.
2. **Replace vs append:** granularity (one build flag vs per-list keys in the file), and where the choice is recorded.
3. **Embedding mechanics:** answer Drew's literal question (string embed + lazy parse vs build.rs codegen of typed consts vs `include!` of generated source vs const-format parsing) against: compile-time validation (malformed file fails the build, not first run), binary size/startup, and how the Nix build supplies the file without exploding the build matrix (flake input / env var / `--cfg`).
4. **Runtime composition:** one documented precedence cascade consistent with `resolve_config`'s existing steps — build-time defaults (file or consts) → serve-launch additive flags → `--no-default-*` skip flags — with topic/secret pair atomicity preserved.
5. **Provenance:** how a built binary reports its defaults' origin (pure consts / file + hash / replaced vs appended), e.g. in a version/about surface.
6. Whether the file format is the same JSON shape as runtime config (one file serving build-time and serve-time) — decide, with reasons.

## Acceptance

- [ ] Record exists and is linked from #5916; an implementer can build the mechanism without further design decisions.
- [ ] The build.rs question is answered against the verified current state (root-package frontend build.rs vs id-core), not the issue's stale premise.
- [ ] No implementation code in this task; implementation slices, if any, filed/linked as separate issues from #5916.
