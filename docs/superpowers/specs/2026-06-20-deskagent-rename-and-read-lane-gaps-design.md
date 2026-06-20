# Rename GuideAgent → DeskAgent and fix read-lane gaps

**Date:** 2026-06-20
**Status:** Design approved — pending implementation plan
**Area:** `app/domains/assistant`
**Supersedes naming in:** `docs/superpowers/specs/2026-06-20-guide-agent-read-lane-design.md`

## Problem

The `2026-06-20` read-lane redesign grew `GuideAgent` from a tool-less
knowledge narrator into the single **read lane** — the read-only counterpart to
`DispatchAgent`'s write lane. It now serves three intents:

1. **Guide** — explain how the platform works (the original role).
2. **Lookup** — live state of one entity ("is Alice free?", "what's Bob's phone?").
3. **Report** — aggregate stats with concern flagging.

Two consequences:

- The name "Guide" now describes **one of three modes**, not the whole. The
  class comment already calls it a *"Read-only desk."*
- A gap analysis of the prompt against the data/contracts it depends on found
  six issues (numbered #1–#6 below), mostly prompt-vs-reality mismatches.

This design renames the agent to `DeskAgent` and fixes all six gaps.

## Scope

- Rename `GuideAgent` → `DeskAgent` (class, file, orchestrator refs, specs,
  cassettes, docs). The app is **not deployed**, so no data migration is
  needed for the persisted `agent:` column.
- Fix gaps #1–#6.

### Non-goals

- No change to read/write **intent routing** or tool ownership (the
  `2026-06-20` design stands).
- No model upgrade — stays `mistral-small-latest`.
- No new read modes or tools.

## Gaps and fixes

### #1 — Currency hardcoded to `$`, data is PHP

**Current state.** `OrdersSummaryToday#execute` returns raw `revenue_cents`
(integer) plus a `currency` string. Its `org_currency` helper probes
`Organization` for `default_currency` / `currency_code` / `currency` —
`Organization` responds to **none** of them, so it always falls through to the
literal `"PHP"`. The report prompt hardcodes `**Revenue** — $X.XX`, and the
concern wording in `PlatformKnowledge` says "revenue is $0". Currency actually
lives in money-rails (`config.default_currency = :php`) and the per-record
`*_currency` columns (all default `"PHP"`).

`Organization.current.currency` does **not** exist and would raise — so the fix
is not prompt-side currency interpolation. Instead let `Money` format the value
(it already knows the symbol for the currency code the tool holds), which also
removes the LLM cents→units division.

**Fix.**

- `OrdersSummaryToday#execute` adds a `revenue` key:
  `Money.new(revenue_cents, currency).format` → e.g. `"₱1,234.00"`. Keep
  `revenue_cents` and `currency` for the `:multi` report half and existing
  tests.
- DeskAgent report prompt renders `**Revenue** — {revenue}` verbatim; drop the
  `$X.XX` hardcode.
- `PlatformKnowledge` concern wording: `revenue is $0` → `revenue is zero`
  (currency-neutral).

### #2 — Wrong code-format examples in the prompt

**Current state.** The prompt tells the model to render codes like `P-ABC`
(hyphenated). Real prefixes have no hyphen for entities: customer `C`
(`record.rb` `prefix: 'C'`), provider `P` (`profile.rb` `prefix: "P"`), order
`O`, session/`Calendar::Event` `Q`. Only catalog codes are hyphenated:
`SVC-`, `PRD-`. The example also omits `SVC-`/`PRD-`/`I…`.

**Fix.** Update the prompt's example codes to real shapes — `C9Q3X`, `P9N1Q`
(no hyphen), `Q8PZ8`, `ONZW4`, plus `SVC-`/`PRD-`/`I…` — mirroring the
`PlatformKnowledge` Codes section exactly.

### #3 — No current-time anchor for time-based concerns

**Current state.** Two concerns are clock-relative (`revenue is zero past
10:00 AM`, `no walk-ins past noon`), plus every `as of HH:MM`. The three
count/summary tools return `recorded_at: Time.current.iso8601`, but the prompt
never tells the model that `recorded_at` *is* "now", and `ListQueue` returns no
`recorded_at` at all (a scoped "who's in the queue?" then has no clock).

**Fix.**

- Prompt: add a line — the read tools return `recorded_at` (ISO-8601); treat it
  as the current time for `as of HH:MM` and for the time-based concerns.
- `ListQueue#execute` adds `recorded_at: Time.current.iso8601` (additive;
  harmless to DispatchAgent, which also calls it).

### #4 — Knowledge voice contradicts the read-only persona

**Current state.** `DeskAgent` is instructed "you never perform, start, or
promise an action, and you never ask staff to confirm anything." But
`PlatformKnowledge::CONTENT` (interpolated whole) promises actions in first
person: "I'll add them as a new walk-in", "I'll offer to queue anyway",
"(I'll confirm first)", "(I'll confirm; needs an open cashier session)". The
model must reconcile a direct contradiction. `PlatformKnowledge` is
DeskAgent-only (DispatchAgent does not interpolate it), so it can be adjusted
freely.

**Fix.** Rewrite the "What you can ask me to do" and "How-to" lines from
first-person promises into neutral platform-behavior statements, e.g.:

- "New walk-ins are added automatically when an unknown name is given."
- "Cancelling a queue entry requires confirmation."
- "Finishing a session and adding items require an open cashier session."

Capability descriptions remain accurate for explaining the platform without
promising the read lane will perform them.

### #5 — Full report needs 4 tool calls with no anti-hallucination guard

**Current state.** "Call all four read tools in any order" assumes reliable
multi-tool orchestration from a small model; if it calls 3 of 4, the bullet
template invites it to fill the missing metric → silent hallucination. No
detection.

**Fix (prompt-only).** Add an honesty rule: "If a metric's tool returned no
data — or you did not call it — state that the metric is unavailable. Never
invent a number." No code/orchestration change (matches YAGNI; a small model
can't be *forced*, but the "fill the blank" incentive is removed).

### #6 — Error fallback tone wrong for reports/lookups

**Current state.** `run_guide` rescues any failure to
`PromptBuilder::META_REPLY` — a platform-help message. A failed
"what's today's revenue?" or "is Alice free?" then gets a knowledge-help reply,
misrepresenting a live-data failure.

**Fix.** Introduce `DeskAgent::READ_FAILURE_REPLY` (e.g. *"I couldn't pull that
just now — please try again in a moment."*) and use it in the rescue, instead
of `META_REPLY`. Neutral whether the failed turn was knowledge, lookup, or
report.

## Rename details (`GuideAgent` → `DeskAgent`)

- `services/guide_agent.rb` → `services/desk_agent.rb`; `class GuideAgent` →
  `class DeskAgent`. Keep the `chat_model`, `temperature 0.3`,
  `mistral-small-latest`, and read-tool set unchanged.
- `orchestrator.rb`: rename refs and helpers — `GuideAgent` →
  `DeskAgent`; `run_guide` → `run_desk`; `resolve_guide_chat` →
  `resolve_desk_chat`; update the `%i[meta lookup report]` route comment and the
  dispatch-filter comments that mention "GuideAgent child chat".
- Specs: `spec/domains/assistant/guide_agent_spec.rb` →
  `desk_agent_spec.rb`; cassette dir
  `spec/cassettes/assistant/guide_agent/` → `spec/cassettes/assistant/desk_agent/`.
- Docs: update `app/domains/assistant/ARCHITECTURE.md`; mark the
  `2026-06-20-guide-agent-read-lane` plan/spec naming as superseded by this
  doc (do not rewrite their history).

## Files touched

- `app/domains/assistant/services/guide_agent.rb` → `desk_agent.rb`
  *(rename + class rename; prompt edits for #2, #3, #4-ref, #5; render `{revenue}`
  for #1; add `READ_FAILURE_REPLY` for #6)*
- `app/domains/assistant/services/orchestrator.rb`
  *(rename refs/helpers; use `READ_FAILURE_REPLY` in the rescue)*
- `app/domains/assistant/services/platform_knowledge.rb`
  *(neutral voice for #4; currency-neutral concern wording for #1)*
- `app/domains/assistant/services/tools/orders_summary_today.rb`
  *(add `revenue` formatted via Money for #1)*
- `app/domains/assistant/services/tools/list_queue.rb`
  *(add `recorded_at` for #3)*
- `spec/domains/assistant/guide_agent_spec.rb` → `desk_agent_spec.rb` + cassettes
- `spec/domains/assistant/.../orders_summary_today` + `list_queue` tool specs
- `app/domains/assistant/ARCHITECTURE.md`

## Testing (RSpec, VCR-tagged for LLM calls)

- `OrdersSummaryToday`: asserts `revenue` is a Money-formatted string with the
  correct symbol; `revenue_cents`/`currency` still present.
- `ListQueue`: asserts `recorded_at` present and ISO-8601.
- `DeskAgent` (renamed specs, re-recorded cassettes under the new dir):
  - Knowledge (`:meta`) regression — answers from `PlatformKnowledge`.
  - Lookup — `find_*` question returns live data, never writes.
  - Scoped stat — single-tool answer.
  - Full report — composes the four read tools, renders the bullet format with
    the org currency symbol, and a `> [!WARNING]` concern when a threshold trips.
  - Missing-metric honesty — a metric with no data reads as "unavailable", not a
    fabricated number (cassette-driven).
- `PlatformKnowledge` (if a spec exists) — neutral-voice wording assertions.
- Classifier / orchestrator specs — updated for the rename only (no behavioral
  change to routing).

## Out of scope (deferred, from the earlier gap analysis)

- `temperature 0.3` vs `0.0` (#7), orphaned `[!CAUTION]` concern types (#8),
  stale DispatchAgent SYNC note (#9), unbounded DeskAgent child-chat context
  growth (#10). Not addressed here.
