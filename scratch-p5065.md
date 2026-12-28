# Implement babysitter-escalation:v1 emission in the conductor (issue #5065)

## Source

Design: `files/opencode-babysitter-design-2026-11-03.md` in the keep-the-four-repos-healthy goal workspace, §4 (payload shape) and §5 follow-up 1 ("Implement emission in the conductor Phase 1 report path per §4"). Issue #5065 is that follow-up. Verified unimplemented 2026-11-14 (task 15183 triage): the live conductor instruction (`hidden_files/openchamber-conductor-instruction.md`, updated 2026-11-13) contains no escalation-payload emission, and no `babysitter-escalation:v1` record exists in `hidden_files/conductor-log.md`; escalations are still prose in cycle reports. The conductor is live (cycles logged today, e.g. 2026-11-14 04:05 CST).

## Work

1. Amend `hidden_files/openchamber-conductor-instruction.md` so that every escalation (ladder step ≥2, stuck-holder, stuck-harvest, waiting-on-Drew) emits one `babysitter-escalation:v1` JSON record with the design §4 fields exactly: schema, session_id, location, bound {task_id, issue, pr}, verdict (enum per §4), first_seen_at, last_activity_at, stall_minutes, pool {provider, model, used_percent, state}, nudges_used_today, ladder_step_reached, action_taken, blocker_verbatim (null allowed), recommended_next, evidence []. Every field present, null where not applicable; record must parse as JSON.
2. Deliver on the three channels the design names: (a) the conductor cycle report, (b) an `agent-note:v1` comment on the bound issue (when a bound issue exists), (c) the park reason on the bound queue task when ladder step 4 is reached.
3. Do NOT change the escalation ladder, verdict rules, or the 20-minute cadence (acceptance constraint on #5065).
4. Verification: the next conductor cycle that escalates at least one session must show the record on the applicable channels; if no natural escalation occurs within a reasonable window, run one conductor cycle against a known stalled/waiting session from the current wall (the log has recurring candidates) or state precisely in the completion note which channel remains unverified and why. A tally of a cycle's escalations must be producible by parsing the records, with no prose reading.

## Acceptance

- [ ] Instruction amended; a diff or excerpt of the new emission section is linked in the completion note on #5065.
- [ ] At least one real `babysitter-escalation:v1` record observed in a conductor cycle report, parseable, all fields present; issue-note and park-reason channels verified or explicitly reported unverified with reason.
- [ ] Ladder/verdict/cadence unchanged (instruction diff touches emission only).
