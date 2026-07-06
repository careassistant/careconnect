# ReAct Assistant Agents — Design

**Date:** 2026-07-06
**Source spec:** `docs/re_act/re_act_specification_v2.md` (v2.2) — the authority for all `re_act` module
semantics (loop, envelope, cascade, elicitation contract).
**Predecessor:** `docs/superpowers/specs/2026-07-06-re-act-v2-phase-5-design.md` — the final hardening
phase of the `re_act` module itself (`app/domains/re_act/`), merged as PR #179. All six phases (0–5) of
the module are complete; this is the first real consumer built on top of it.
**Ported domain logic from:** `app/domains/assistant/services/booking_agent/` (tools, prompt) and
`app/domains/assistant/services/desk_agent.rb` (CRUD/inquiry + analytics sections) — the existing v3
LLM-orchestrator agents. This work does not modify, wire into, or replace those; it is a second,
independent agent tree built on the newer `re_act` module.

---

## 1. Context & Decisions

The `re_act` module (spec, phases 0–5) is complete but has zero real consumers — only neutral demo
fixtures (`ReActDemo::*` in `spec/support/re_act_demo.rb`) exercise it. The Phase 5 design's standing
memory note deferred pipelines and the `AgentRunJob` host generator until a real consumer existed to
design them against. This is that consumer: a care_connect staff assistant with three specialist
sub-agents, built entirely on the `re_act` delegation-tree primitive (spec §7).

**Decisions made in this brainstorm:**

1. **Location: `app/domains/re_act/agents/`**, not the spec's literal host-app convention
   (`app/agents/`) or `app/domains/assistant/agents/`. This nests care_connect-domain-coupled agent
   classes inside the otherwise domain-agnostic `re_act` module folder — a deliberate deviation from
   the module's own "knows nothing of the host app" dependency rule, chosen explicitly by the project
   owner over the spec-literal alternative.
2. **Scope: agent/tool definitions only.** No changes to the existing v3 request path
   (`Assistant::Orchestrator`, `ConfirmGate`, `CategoryClassifier`, the Messenger webhook). The new
   agents are registered and spec-covered — runnable via `ReAct.spawn` + `AgentRunJob` in tests/console
   — but nothing routes live staff traffic to them yet. Wiring a real entry point, and revisiting
   pipelines/the `AgentRunJob` generator, is future work now that this consumer exists.
3. **Tools are fresh `ReAct::Domain::Ports::Tool` implementations**, not wrappers around the v3
   `Assistant::Tools::Base`/RubyLLM-tool-shaped classes — no coupling between the two agent stacks at
   the agent-framework layer. They still call the same underlying **data/domain layer** directly
   (`Customer::Record`, `Provider::Profile`, `Calendar::Event`, `Broadcaster`), and — for analytics
   specifically — the existing `Assistant::Analytics::Spec`/`Query`/`Registry` query-builder engine
   (583 lines of whitelisted model/metric/group_by/filter/date-range logic). Re-deriving that whitelist
   independently was considered and rejected: duplicating a security-relevant whitelist is a real risk
   (getting the *new* one wrong grants an LLM-driven query broader access than intended), on top of two
   query engines drifting out of sync. Treated the same as the ActiveRecord models underneath it — a
   domain-layer dependency any tool may call, fresh agent-framework code or not.
4. **All tools live flat under `ReAct::Tools::*`** (`app/domains/re_act/agents/tools/`), not nested
   under an owning agent's namespace, so any current or future agent can reuse any tool (e.g.
   `find_provider` is used by both `BookingAgent` and `ClerkAgent`).
5. **Each of the 4 agents declares its own `model` call independently** (not inherited from a shared
   constant) — all four currently `"mistral-small-latest"`/`:mistral`, but each is a one-line, isolated
   change if a specific agent's role warrants a different model later.
6. **Clerk includes desk_agent's platform-knowledge Q&A**, grounded in the existing
   `Assistant::PlatformKnowledge::CONTENT` module (a plain content constant, referenced directly — same
   status as the analytics engine reuse in decision 3), alongside customer CRUD and entity inquiry.
7. **Analytics chart output is explicitly deferred, not silently dropped.** Desk_agent's
   `chart_hint`/`ChartDeriver`/`ChartBuilder` is host-UI rendering wiring tied to its own response
   envelope shape; `re_act`'s envelope contract (§10) is different and no host UI consumes it yet. Noted
   as a documented future item (§8) rather than omitted without a trace.
8. **Broadcaster wiring is in scope, not deferred** (revised after initial brainstorm — see §3). Write
   tools call `Assistant::Broadcaster` — the same `CurrentAttributes` accumulator the v3 tools use — via
   a small shared `ReAct::Tools::Broadcasts` module; `ReAct::AgentRunJob` gains one
   `Assistant::Broadcaster.push` call mirroring `Assistant::Orchestrator::Actor#run_actor`. Small,
   additive, one line in a core `re_act` file — distinct from the larger "live entry point" item (§8/Out
   of Scope), which is about routing live staff traffic, not this broadcast plumbing.

**Standing decisions carried forward from the `re_act` module itself:** owner is `Account`
(`ReAct::Chat#account`, not the spec's literal `user`); tenant switching happens at the job boundary
(`ReAct::AgentRunJob#perform` wraps in `organization.switch`), so every tool below runs with the correct
tenant schema already active — no tenant-handling code needed in the tools themselves.

---

## 2. Layout

```
app/domains/re_act/agents/
├── assistant_agent.rb              # ReAct::AssistantAgent — root orchestrator
├── booking_agent.rb                # ReAct::BookingAgent
├── clerk_agent.rb                  # ReAct::ClerkAgent
├── analytics_agent.rb              # ReAct::AnalyticsAgent
└── tools/                          # ReAct::Tools::* — shared across agents
    ├── book_appointment.rb         # confirmable? false — booking
    ├── cancel_booking.rb           # confirmable? true  — booking
    ├── reschedule_booking.rb       # confirmable? true  — booking
    ├── list_available_slots.rb     # read               — booking
    ├── list_bookings.rb            # read               — booking
    ├── list_available_providers.rb # read               — booking
    ├── find_provider.rb            # read               — booking + clerk
    ├── find_customer.rb            # read               — clerk
    ├── create_customer.rb          # confirmable? false — clerk
    ├── update_customer.rb          # confirmable? true  — clerk
    ├── find_service.rb             # read               — clerk
    └── analyze.rb                  # read               — analytics
```

**Namespace derivation (Zeitwerk):** `config/application.rb` pushes every immediate subdirectory of
`app/domains/re_act/` as its own autoload root collapsed into the `ReAct` namespace (confirmed against
`services/agents/base.rb` → `ReAct::Agents::Base`, `jobs/agent_run_job.rb` → `ReAct::AgentRunJob`). So
`agents/assistant_agent.rb` → `ReAct::AssistantAgent` (flat), and `agents/tools/book_appointment.rb` →
`ReAct::Tools::BookAppointment` (one nested namespace level, from the `tools/` subfolder). No collision
with the existing `ReAct::Agents` module (`Base`/`Registry`) — different constant entirely.

---

## 3. Tools (`ReAct::Tools::*`)

Each is a `ReAct::Domain::Ports::Tool` subclass: `name`, `description`, `schema` (a Hash of
`param => {type:, description:, required:}`), `confirmable?`, `call(context:, **args)` →
`Dry::Monads::Result` (`Success(String|Hash)` / `Failure[:tool_error, msg]`). None override `allowed?`
(default `true` — no host authorization policy requested for this pass).

| Tool | Ported from (v3) | Behavior |
|---|---|---|
| `BookAppointment` | `Assistant::BookingAgent::Tools::BookAppointment` | Schedules a future appointment. Auto-runs (`confirmable? false`, matches v3 `trusted? true`). |
| `CancelBooking` | `...Tools::CancelBooking` | Cancels a tentative booking. Gated (`confirmable? true`, matches v3 `trusted? false`). |
| `RescheduleBooking` | `...Tools::RescheduleBooking` | Moves a tentative booking. Gated. |
| `ListAvailableSlots` | `...Tools::ListAvailableSlots` | Open slots for a provider on a date. Read. |
| `ListBookings` | `...Tools::ListBookings` | Bookings by customer/provider/status. Read. |
| `ListAvailableProviders` | `Assistant::Tools::ListAvailableProviders` | Providers free right now. Read. **New for booking** — v3's `BookingAgent` had no provider lookup of its own; this closes that gap per this task's ask. |
| `FindProvider` | `Assistant::Tools::FindProvider` | Look up providers by name/code, with busy status. Read. Shared by booking + clerk. |
| `FindCustomer` | `Assistant::Tools::FindCustomer` | Look up customers by name/code/phone. Read. |
| `CreateCustomer` | `Assistant::Tools::CreateCustomer` | Create a customer. Auto-runs (matches v3 `trusted? true`). |
| `UpdateCustomer` | `Assistant::Tools::UpdateCustomer` | Update a customer's fields. Gated (matches v3 `trusted? false`). |
| `FindService` | `Assistant::Tools::FindService` | Look up a catalog service. Read. |
| `Analyze` | `Assistant::Tools::Analyze` | Structured analytics query. Read. **Delegates to `Assistant::Analytics::Spec.call`/`Query.call`** (decision 3) — the tool itself is fresh (`Ports::Tool`, not `RubyLLM::Tool`), the query engine underneath is reused. |

Write tools call `Assistant::Broadcaster` (decision 8) — the accumulation half of the v3 pattern
(`Assistant::Tools::Base#broadcast_customers`/`#broadcast_providers`), factored into a small shared
`ReAct::Tools::Broadcasts` module (`broadcast_customer`/`broadcast_provider`, included by every write
tool) rather than duplicated per tool. The flush half (`Assistant::Broadcaster.push`) is added to
`ReAct::AgentRunJob#perform` — one line, mirroring `Assistant::Orchestrator::Actor#run_actor`'s
`Broadcaster.push` call after its transaction. `Assistant::Broadcaster` is a `CurrentAttributes`
accumulator (backed by `ChatChannel.broadcast_to`, ActionCable — not Turbo Streams), not agent-stack
specific — both v3 and this tree share the same buffer, so either stack's writes reach the same live UI.

Small helpers each tool needs (`find_booking(hashid)` via `Calendar::Event.find_by_hashid`,
`parse_datetime`/`parse_date`) are kept as private methods local to each tool class — no new shared
concern module. Given only 3–4 tools need them, a shared module would be premature abstraction over a
handful of lines each (YAGNI); revisit if a fourth or fifth consumer makes the duplication load-bearing.

---

## 4. Agents

| Agent | `agent_name` | Tools | Elicitation | `max_steps` |
|---|---|---|---|---|
| `ReAct::AssistantAgent` (root) | `"assistant"` | `AskUserTool` + `sub_agent :booking`, `:clerk`, `:analytics` | Real budgeted prompt (budget 2) | 8 |
| `ReAct::BookingAgent` | `"booking"` | `BookAppointment`, `CancelBooking`, `RescheduleBooking`, `ListAvailableSlots`, `ListBookings`, `FindProvider`, `ListAvailableProviders` | `ReAct::Elicitation::ZERO_BUDGET` | 6 |
| `ReAct::ClerkAgent` | `"clerk"` | `FindCustomer`, `CreateCustomer`, `UpdateCustomer`, `FindProvider`, `FindService` | `ZERO_BUDGET` | 6 |
| `ReAct::AnalyticsAgent` | `"analytics"` | `Analyze` | `ZERO_BUDGET` | 4 |

All default `Policy` values otherwise apply (`max_depth: 2` — sufficient since sub-agents don't delegate
further; default breaker thresholds; default `confirmation_mode: :confirmable_tools`).

### 4.1 `AssistantAgent` (root orchestrator)

- **Role:** identity + routing framing only — *not* a hand-rolled ReAct loop like v3's
  `BookingAgent::Prompt` had to be (that existed because v3 had no generic loop framework; `re_act`'s
  `Prompt.system_for` already assembles ROLE/REASONING/TOOLS/ELICITATION/OUTPUT slots, spec §9.1). States
  it is the Care Connect staff assistant, that it never performs domain actions directly, and delegates
  booking/customer/analytics work to its three specialists via their `description` (slot-3 metadata,
  spec §7.1's awareness doctrine — it knows each child only as name + one-line capability description).
- **Elicitation (real, budgeted — the one agent in this tree with human contact):** must satisfy the
  registry's `ensure_elicitation_contract!` lint (four textual markers — ask-vs-assume boundary,
  ask-before-act framing, budget, options discipline). Budget: 2 questions per run — enough to
  disambiguate across a routing decision (e.g. "which customer" spanning two sub-agent domains) without
  inviting excessive back-and-forth; spent budget falls back to an explicit stated assumption in the
  final answer, per spec §9.3.
- **`sub_agent` descriptions** (the only thing a parent ever knows about a child, spec §7.1):
  - `:booking` — "Delegates future appointment booking, cancellation, rescheduling, and provider
    availability lookups for one customer/provider pair. Provide the customer code, provider code (if
    known), and the requested date/time or action."
  - `:clerk` — "Delegates customer record lookups, creation, updates, general customer/provider/service
    inquiries, and platform how-it-works questions. Provide the customer's name/code/phone or the
    inquiry itself."
  - `:analytics` — "Delegates operational reporting and analytics queries (revenue, counts, trends,
    rankings) over orders/sessions/customers/providers/services/products. Provide the metric, time
    range, and any breakdown needed."

### 4.2 `BookingAgent`

- **Role:** adapted from `Assistant::BookingAgent::Prompt` — code-prefix identification (`C`/`P`/`Q`),
  the conflict-then-retry worked example (try requested time → `list_available_slots` on conflict →
  propose alternatives), "booking is additive and auto-executes." Drops the v1-era hand-rolled
  thought/action/observation output-contract section (the framework's job now) and the "confirmation is
  handled deterministically outside your reasoning" line (still true, but now it's the `confirmable?`
  gate rather than bespoke v3 logic — nothing in the prompt needs to explain the mechanism).
  `find_provider`/`list_available_providers` are new capabilities relative to v3's `BookingAgent` (which
  explicitly had none), so the role prompt adds guidance for when to use them (no provider code named →
  look one up or list available ones, rather than asking immediately).
- **Elicitation:** `ZERO_BUDGET`. An unresolvable ambiguity (e.g. a customer named without a code, which
  this agent still cannot look up) surfaces as a plain clarifying question *in its final answer text* —
  not a suspend — exactly matching v3's original design ("finish and ask for the code instead of
  guessing"). The root can relay that up via its own `ask_user` if it judges the ambiguity worth a human
  round trip.

### 4.3 `ClerkAgent`

- **Role:** adapted from `Assistant::DeskAgent`'s CRUD-adjacent and knowledge sections — grounded in
  `Assistant::PlatformKnowledge::CONTENT` for "how does the platform work" questions (decision 6), plus
  live entity lookups (customer, provider, service) and customer CRUD. Excludes desk_agent's analytics
  section entirely (that's `AnalyticsAgent`'s job) and its report-composition instructions. Same
  knowledge-question discipline as desk_agent: answer only from the Knowledge content, never invent
  capabilities/fields/rules, point to the admin panel for anything this agent's tools don't cover
  (deletes, refunds, exports, payment capture).
- **Elicitation:** `ZERO_BUDGET`, same reasoning as booking.

### 4.4 `AnalyticsAgent`

- **Role:** adapted from `Assistant::DeskAgent`'s analytics section — the `analyze` tool's query
  vocabulary (model/mode/metric/group_by/filters/date_range/order/limit), the "never compute or invent a
  number" discipline, date-range anchoring to "today." Drops the canonical fixed-report-tools section
  (this task's earlier scope decision: analytics here is the open-ended query tool only, not the four
  canonical `list_queue`/`count_*`/`orders_summary_today` tools) and all chart-rendering instructions.
- **Elicitation:** `ZERO_BUDGET`.

---

## 5. Confirmation & cascade behavior (inherited from the module, not new work)

Nothing bespoke here — this section documents how the existing `re_act` mechanics apply to this tree,
since it's the first time they're exercised by more than demo fixtures:

- A gated tool (`CancelBooking`, `RescheduleBooking`, `UpdateCustomer`) fires the confirmation gate
  inside `BookingAgent`/`ClerkAgent` (depth 1). Per spec §7.2/§7.3, that child suspends
  `awaiting_confirmation`, the root (`AssistantAgent`, depth 0) flips `blocked`, and the envelope
  returned to the caller carries `chain: ["assistant", "booking"]` (or `"clerk"`), `pending_tool`,
  `pending_args`. Resume descends back through the same path, executing frozen args on approval.
- The root's own `ask_user` calls behave identically to `ReActDemo::AskerAgent` (spec §7.4) — the chat
  suspends `awaiting_input` at depth 0 directly (no cascade needed, since the root itself asked).

---

## 6. Testing Summary

- **Tools** (`spec/domains/re_act/agents/tools/*_spec.rb`): one spec per tool, real factory-built records
  (no mocking `Customer::Record`/`Provider::Profile`/`Calendar::Event`), asserting the
  `Success`/`Failure` `Result` shape and `it_behaves_like "a ReAct tool port"`
  (`spec/support/shared_examples/re_act_tool_port.rb`) for the `Ports::Tool` contract.
- **Agent configs** (`spec/domains/re_act/agents/*_spec.rb`): `.config` wires the expected tools,
  `sub_agent` references, `elicitation_prompt`, and `policy` for each of the four classes.
- **Registry lint**: no new spec needed — the existing `registry_spec.rb`'s `lint!` coverage
  automatically exercises every registered agent's elicitation prompt, including these four once loaded;
  confirms the root's real elicitation prompt passes `ensure_elicitation_contract!` and the three
  `ZERO_BUDGET` leaves pass as they already do for `ReActDemo`'s.
- **Integration** (`spec/domains/re_act/integration/`, VCR-recorded): a booking round trip (book, hit a
  conflict, retry against `list_available_slots`), a gated customer update (create auto-runs →
  `awaiting_confirmation` → approve → `completed`), an analytics query, and one elicitation eval pinning
  the root's ask-vs-assume boundary (ambiguous cross-agent request → asks; unambiguous → routes directly)
  per spec §11.4's one-correct/one-incorrect-ask pattern. One cascade spec verifying a leaf-level gate
  (e.g. `UpdateCustomer` inside `ClerkAgent`) bubbles `awaiting_confirmation` to the root envelope with
  the correct `chain`.
- No changes anywhere in `spec/domains/assistant/` (v3) or its cassettes — this tree is fully additive.

---

## 7. Out of Scope

| Item | Reason |
|---|---|
| Live entry point (Messenger webhook, new route, or replacing `Assistant::Orchestrator`) | Scope decision — definitions only this pass; revisit once this tree is validated |
| Chart output for `AnalyticsAgent` (`chart_hint`, `ChartDeriver`/`ChartBuilder` equivalent) | **Deferred, not dropped** (decision 7) — desk_agent's chart derivation is tied to its own response shape; `re_act`'s envelope (§10) has no chart convention yet. Natural next step: an `output_schema` on `AnalyticsAgent` once a host UI consumes `re_act` envelopes and needs rendered charts. |
| Fixed canonical report tools (`list_queue`, `count_walk_ins_today`, `count_new_customers_today`, `orders_summary_today`) | Scope decision — `analyze` alone covers both canonical and custom reports for this tree |
| Host authorization (`allowed?` overrides) | No policy requirements identified for this pass; all tools use the port default (`true`) |
| Pipelines (spec §7.5), `AgentRunJob` host generator | Still deferred per the Phase 5 memory note — this consumer existing doesn't by itself require either yet; revisit if a concrete multi-stage or generator need shows up while building this tree |
