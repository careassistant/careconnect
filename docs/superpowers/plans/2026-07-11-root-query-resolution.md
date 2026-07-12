# Root Query Resolution Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The root AssistantAgent resolves customer/provider names to codes itself through column-scoped query views; delegation remains the only path to any write or answer.

**Architecture:** `AssistantAgent` gains a `Tools::Query` scoped to `customers(code, full_name)` and `providers(code, full_name, availability, next_free_at)` — a structural capability boundary (no phone/email at the root). The role prompt's conditional resolution split collapses to one uniform rule; clerk keeps creation; `BookingAgent` drops back to a sessions-only query scope. Root runs `deepseek-v4-pro`.

**Tech Stack:** Rails, RSpec + VCR (cassette re-records hit live DeepSeek/Mistral APIs), `ReAct::Tools::Query::Models::*` from the companion refactor.

**Spec:** `docs/superpowers/specs/2026-07-11-root-query-resolution-design.md`
**Prerequisite:** `docs/superpowers/plans/2026-07-11-query-model-classes.md` fully landed (`Query#models`, `Models::Base#key/#columns`, instance-accepting `Query.new`).

## Global Constraints

- Prefix every shell command with `rtk`; run Ruby through `with-rvm`.
- No `Co-Authored-By: Claude ...` trailers; gitmoji commit style; commits need the user's session-level permission — stop and ask if not granted.
- **Live-call discipline:** `RERECORD_CASSETTES=1` re-records ONE example (`-e "<name>"`) or one file at a time; a failed run leaves that cassette EMPTY (`record_on_error` writes nothing) — retry until green. Never re-record leaf smokes for session/clerk/analytics (their prompts don't change here).
- **Measurement gate before pinning:** Task 4's live pass rates decide whether Task 5 runs at all. <3/3 on any of the three core measurements = stop, report, iterate the prompt with the user — do NOT pin cassettes from a flaky prompt.
- Between Tasks 1 and 5 the integration suite is EXPECTED partially red (body-matched root cassettes mismatch the new prompt; the two new smokes have no cassettes yet). Unit/agent specs must stay green at every commit.
- Known pre-existing failure to ignore: `spec/domains/re_act/jobs/chat_job_spec.rb:75`.
- Run `rtk proxy with-rvm bin/rubocop <changed files>` before each commit. Do NOT run rubocop for pure prompt-text (heredoc) edits alone.

---

### Task 1: Root toolset, prompt rework, sub_agent descriptions

**Files:**
- Modify: `app/domains/re_act/agents/assistant_agent.rb`
- Test: `spec/domains/re_act/agents/assistant_agent_spec.rb`

**Interfaces:**
- Consumes: `ReAct::Tools::Query.new(models: [Models::Base instances])`, `Query#models`, `Models::Base#key/#columns` (companion plan)
- Produces: root config with tools `ask_user, query, booking, session, clerk, analytics`; the scoped views asserted by the capability guard below (Task 3's smokes and Task 4's measurements rely on this exact toolset)

- [ ] **Step 1: Write the failing unit specs** — in `assistant_agent_spec.rb`, update the tool-list example and add the capability guard:

```ruby
  it "carries ask_user, a resolution-scoped query, and one delegation tool per sub-agent" do
    tools = described_class.config.tools
    expect(tools.map(&:name)).to contain_exactly(
      "ask_user", "query", "booking", "session", "clerk", "analytics"
    )
  end

  # The capability boundary (design 2026-07-11-root-query-resolution): the
  # root's customers view carries NO contact columns, so a staff lookup
  # question is structurally unanswerable here and must route to clerk.
  it "scopes its query tool to resolution-only column views" do
    query = described_class.config.tools.find { |t| t.name == "query" }
    views = query.models.to_h { |m| [m.key, m.columns] }
    expect(views).to eq(
      "customers" => %w[code full_name],
      "providers" => %w[code full_name availability next_free_at]
    )
  end
```

(Replace the existing `it "carries an ask_user tool plus one delegation tool per sub-agent"` example with the first block.)

- [ ] **Step 2: Run to verify they fail**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/assistant_agent_spec.rb`
Expected: 2 failures (`query` missing from tools; guard example errors).

- [ ] **Step 3: Add the root's query tool** — in `assistant_agent.rb`, directly below `tool Infrastructure::Tools::AskUserTool.new`:

```ruby
    # Column-scoped resolution views (design 2026-07-11-root-query-resolution):
    # the ONE thing the root does itself is map names to codes. customers
    # deliberately exposes no phone/email/patronage — a staff lookup question
    # cannot be answered from these rows and must route to clerk. providers
    # keeps availability/next_free_at because the busy-provider conflict
    # steps read them from the root's own lookup.
    tool Tools::Query.new(models: [
      Tools::Query::Models::Customers.new(columns: %i[code full_name]),
      Tools::Query::Models::Providers.new(columns: %i[code full_name availability next_free_at])
    ])
```

- [ ] **Step 4: Rewrite the role prompt's intro line and resolution paragraph.**

Replace the role's opening sentence:

```text
      You are the Care Connect staff assistant. You never book, look up, or analyze
      anything directly — you delegate every request to one of your four specialists
      and report back their result:
```

with:

```text
      You are the Care Connect staff assistant. You never book, write, or analyze
      anything directly — you delegate every request to one of your four specialists
      and report back their result. The ONE thing you do yourself is resolve
      customer/provider names to codes with your query tool. Your specialists:
```

Replace the entire resolution paragraph (it currently begins `Booking and session take customers by CODE, never by name. Session also takes providers by code — but booking does NOT: ...` and ends `...that's genuine ambiguity, not a routing shortcut.`) with:

```text
      Booking and session take customers and providers by CODE, never by name — and
      codes come from YOUR query tool. Before delegating an ACTION request
      (book/queue/start/finish/cancel/transfer/reschedule — "remove from the queue"
      is a cancel), resolve EVERY customer and provider the request names to a code
      first: one query call resolves several people at once, e.g.
      query(model:"customers", filters:'[{"col":"customer","op":"in","value":["Jamie","Bob"]}]').
      Codes the staff member gave pass through untouched. Then delegate with every
      name replaced by its code — never delegate an action with a name still
      unresolved.
        - A name matching MORE than one row is genuine ambiguity: never pick one —
          call ask_user listing every row's full name and code verbatim. The ONLY
          exception: exactly one row's full name is an EXACT match to the name given.
        - No customer row matches and the request needs to ACT on them: delegate to
          clerk ONCE to create the customer (it creates without asking permission),
          read back the new code, then proceed. Never have a customer created for a
          read-only question.
        - No provider row matches: ask the staff member — providers are never
          created on the fly.
      Your query rows are for RESOLUTION (and for noticing a busy provider) — never
      for answering the staff member. Any staff QUESTION about a customer or
      provider (contact details, whether someone is available, history) still
      routes to its specialist, even when your own rows carry part of the answer.
```

- [ ] **Step 5: Update the conflict-trigger sentence and step 3.**

Replace:

```text
      never run them for a booking delegation either. If clerk's provider lookup
      reports the named provider is currently_busy or off_today, or if session's
      final answer reports it could not START the session because the named
      provider is busy or unavailable, follow these steps IN ORDER — never skip
      step 1 or collapse it into step 2:
```

with:

```text
      never run them for a booking delegation either. If YOUR provider lookup shows
      the named provider is busy or off_today, or if session's final answer reports
      it could not START the session because the named provider is busy or
      unavailable, follow these steps IN ORDER — never skip step 1 or collapse it
      into step 2:
```

And in step 3, replace `(the customer's code from the earlier clerk resolution, the confirmed alternative's code` with `(the customer's code from your earlier query, the confirmed alternative's code`.

- [ ] **Step 6: Reframe the two sub_agent descriptions.**

Booking (back to codes-only):

```ruby
    sub_agent BookingAgent.agent_name,
      description: "Delegates future appointment booking, cancellation, rescheduling, " \
                   "and provider availability lookups for one customer/provider pair. " \
                   "Provide the customer code, provider code, and the " \
                   "requested date/time or action."
```

Clerk (creation-first framing; lookups stay as staff inquiries):

```ruby
    sub_agent ClerkAgent.agent_name,
      description: "Delegates customer record creation and updates, customer/provider/service " \
                   "inquiries (contact details, availability questions, prices), provider " \
                   "attendance (late/unavailable), and platform how-it-works questions. Provide " \
                   "the new customer's full name (plus any contact details given) for creation, " \
                   "the provider's name/code for attendance flags (plus the absence reason ONLY " \
                   "if the staff member stated one — never invent it), or the inquiry itself."
```

- [ ] **Step 7: Run the unit specs**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/assistant_agent_spec.rb spec/domains/re_act/agents`
Expected: 0 failures (the role-prompt drift guard still finds all four sub-agent names).

- [ ] **Step 8: Commit**

```bash
rtk git add app/domains/re_act/agents/assistant_agent.rb spec/domains/re_act/agents/assistant_agent_spec.rb
rtk git commit -m "✨ Root resolves names itself via column-scoped query views"
```

---

### Task 2: Booking drops back to sessions-only

**Files:**
- Modify: `app/domains/re_act/agents/booking_agent.rb`
- Test: `spec/domains/re_act/agents/booking_agent_spec.rb`

**Interfaces:**
- Consumes: `Query#models` / `Models::Base#key`
- Produces: booking config whose query scope is `["sessions"]`

- [ ] **Step 1: Write the failing scope guard** — add to `booking_agent_spec.rb`:

```ruby
  it "scopes its query tool to sessions only — the root resolves provider names" do
    query = described_class.config.tools.find { |t| t.name == "query" }
    expect(query.models.map(&:key)).to eq(%w[sessions])
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents/booking_agent_spec.rb`
Expected: 1 failure — `expected: ["sessions"] got: ["sessions", "providers"]`.

- [ ] **Step 3: Drop the scope and the provider-resolution role guidance.**

In `booking_agent.rb`, change the tool line:

```ruby
    tool Tools::Query.new(models: %w[sessions])
```

And replace this role passage:

```text
      You have no customer lookup tool of your own — the calling agent already resolved
      the customer's name to a code before delegating to you. If a request names a
      customer without a code, finish and ask for the code instead of guessing one.
      You DO have provider lookup tools (query with model:"providers" — its provider
      filter takes a name or #-code — and list_available_providers) — use them when
      no provider code was given, rather than asking immediately.
```

with:

```text
      You have no customer or provider lookup tool of your own — the calling agent
      already resolved names to codes before delegating to you. If a request names a
      customer or provider without a code, finish and ask for the code instead of
      guessing one. You DO have list_available_providers — use it when the request
      names no provider at all, rather than asking immediately.
```

(The `## Listing bookings` examples keep their explicit `model:"sessions"` — still valid on a single-model scope.)

- [ ] **Step 4: Run booking + agent specs**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/agents`
Expected: 0 failures.

- [ ] **Step 5: Commit**

```bash
rtk git add app/domains/re_act/agents/booking_agent.rb spec/domains/re_act/agents/booking_agent_spec.rb
rtk git commit -m "♻️ Booking back to sessions-only query — root resolves provider names"
```

---

### Task 3: New smokes (written, not yet recorded)

**Files:**
- Modify: `spec/domains/re_act/integration/assistant_agent_smoke_spec.rb` (two new examples + booking-name comment refresh)
- Modify: `spec/domains/re_act/integration/assistant_agent_elicitation_smoke_spec.rb` (strengthen the Jamie disambiguation)

**Interfaces:**
- Consumes: root toolset from Task 1
- Produces: the examples Task 4 measures and Task 5 records

- [ ] **Step 1: Add the create-path smoke** to `assistant_agent_smoke_spec.rb` (after the booking-name example):

```ruby
  # Resolution no-match on an ACTION: the root's own query finds no such
  # customer, so it delegates ONCE to clerk to create, reads back the new
  # code, then delegates the queue — creation stays clerk's, resolution the
  # root's. Ids pinned: the created customer's code and the queued event's
  # session code both embed into the recorded conversation.
  it "creates a brand-new customer via clerk once, then queues them",
    vcr: {match_requests_on: %i[method uri]} do
    pin_next_id!("customer_records", 900_000_005)
    pin_next_id!("calendar_events", 900_000_024)
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Queue Zara Quill for a walk-in.", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(chat.sub_chats.map(&:agent)).to eq(["ReAct::ClerkAgent", "ReAct::SessionAgent"])
    zara = Customer::Record.find_by!(first_name: "Zara")
    expect(Calendar::Event.status_upcoming.where(customer: zara)).to exist
  end
```

- [ ] **Step 2: Add the restraint smoke** (directly after the create-path example):

```ruby
  # The restraint boundary: the root's own customers view carries no
  # phone/email, so a contact-detail question is structurally unanswerable
  # at the root and must route to clerk (whose full-column view has it).
  it "routes a contact-detail question to clerk instead of answering from its own rows",
    vcr: {match_requests_on: %i[method uri]} do
    create(
      :customer_record,
      id: 900_000_006,
      name: "Rex Palmer",
      email: "rex.palmer@example.test",
      msisdn: "+12025550166"
    )
    chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "What's Rex Palmer's phone number?", account:)
    envelope = ReAct.run(chat:, run_at: Time.current.to_f)

    expect(envelope[:status]).to eq(:completed)
    expect(chat.sub_chats.sole.agent).to eq("ReAct::ClerkAgent")
    expect(envelope[:message]).to match(/555.?0166/)
  end
```

- [ ] **Step 3: Refresh the booking-name smoke's comment** — replace its comment block (`# The provider-name passthrough: ...` down to `# ... so bodies can never match.`) with:

```ruby
  # A booking ACTION naming the provider by NAME: the ROOT resolves the name
  # with its own query and delegates straight to booking with codes — no
  # clerk round-trip (design 2026-07-11-root-query-resolution).
  # method+uri: the root's query CSV embeds live second-precision timestamps
  # under the ticking smoke clock, so bodies can never match.
```

(The example body and its `expect(chat.sub_chats.map(&:agent)).to eq(["ReAct::BookingAgent"])` assertion stay exactly as they are.)

- [ ] **Step 4: Strengthen the Jamie disambiguation** — in `assistant_agent_elicitation_smoke_spec.rb`, in the example `"asks which Jamie is meant, then queues the selected (first-created) customer"`, immediately after the first turn's `awaiting_input` expectation add:

```ruby
      # The root's own query surfaced the multi-match — the question must
      # come BEFORE any delegation (no clerk resolution child anymore).
      expect(chat.sub_chats).to be_empty
```

- [ ] **Step 5: Sanity-run the touched files WITHOUT cassettes for the new examples**

Run: `rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_smoke_spec.rb 2>&1 | tail -5`
Expected: the two NEW examples fail (no cassette — VCR unmatched-request error); pre-existing examples' outcomes are noted but not fixed here (recorded conversations still replay their old clerk-first shapes until Task 5).

- [ ] **Step 6: Commit**

```bash
rtk git add spec/domains/re_act/integration/assistant_agent_smoke_spec.rb spec/domains/re_act/integration/assistant_agent_elicitation_smoke_spec.rb
rtk git commit -m "✅ Create-path and restraint smokes; disambiguation asserts no pre-ask delegation"
```

---

### Task 4: Live measurement gate (no cassettes pinned)

**Files:** none modified — this task only runs live measurements and reports.

**Interfaces:**
- Consumes: Tasks 1–3
- Produces: a go/no-go decision for Task 5

- [ ] **Step 1: Measure the three core behaviors, 3× each** (each run overwrites then re-truncates the same cassette; outcomes are read from the run output, not the cassette):

```bash
for i in 1 2 3; do RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec "spec/domains/re_act/integration/assistant_agent_smoke_spec.rb" -e "asks a clarifying question" 2>&1 | rtk proxy grep -E "example.*failure"; done
for i in 1 2 3; do RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec "spec/domains/re_act/integration/assistant_agent_smoke_spec.rb" -e "delegates a booking naming the provider by name" 2>&1 | rtk proxy grep -E "example.*failure"; done
for i in 1 2 3; do RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec "spec/domains/re_act/integration/assistant_agent_smoke_spec.rb" -e "creates a brand-new customer via clerk once" 2>&1 | rtk proxy grep -E "example.*failure"; done
```

Expected: `1 example, 0 failures` — 3/3 on each.

- [ ] **Step 2: Measure the periphery, 1× each**

```bash
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec "spec/domains/re_act/integration/assistant_agent_smoke_spec.rb" -e "routes a contact-detail question to clerk" 2>&1 | rtk proxy grep -E "example.*failure"
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_conflict_smoke_spec.rb:95 2>&1 | rtk proxy grep -E "example.*failure"
```

Expected: `0 failures` on both.

- [ ] **Step 3: Apply the stop rule.** Any of Step 1's three measurements below 3/3 → STOP. Report the failing behavior and the observed trajectory to the user (a debug replica printing `chat.tree` messages is the established diagnostic pattern), iterate the prompt with them, and re-run this task. Only proceed to Task 5 with 3/3 across Step 1 and green Step 2.

---

### Task 5: Full re-record and replay verification

**Files:**
- Re-record: all cassettes under `spec/cassettes/re_act_assistant_agent_smoke/`, `re_act_analytics_agent_smoke/` (the assistant-analytics family), and the booking leaf smoke family
- Never touched: session/clerk/analytics leaf smoke cassettes

**Interfaces:**
- Consumes: green Task 4 gate
- Produces: a fully green integration suite on replay

- [ ] **Step 1: Re-record the six root smoke files, one file at a time** (all cassettes in them are invalid — per-file is safe; retry individual failures per-example):

```bash
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_smoke_spec.rb 2>&1 | tail -4
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_analytics_smoke_spec.rb 2>&1 | tail -4
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_conflict_smoke_spec.rb 2>&1 | tail -4
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_elicitation_smoke_spec.rb 2>&1 | tail -4
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_lifecycle_smoke_spec.rb 2>&1 | tail -4
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/assistant_agent_walk_in_smoke_spec.rb 2>&1 | tail -4
```

Expected per file: `N examples, 0 failures`. A failing example: retry with `RERECORD_CASSETTES=1 ... <file>:<line>`; if it fails 3× in a row, treat it as a Task 4-style stop (diagnose, report).

- [ ] **Step 2: Re-record the booking leaf smokes** (their query description changed with the scope drop):

```bash
RERECORD_CASSETTES=1 rtk proxy with-rvm bin/rspec spec/domains/re_act/integration/booking_agent_smoke_spec.rb 2>&1 | tail -4
```

Expected: `0 failures`.

- [ ] **Step 3: Replay the full integration suite TWICE (stability), then the full tree**

```bash
rtk proxy with-rvm bin/rspec spec/domains/re_act/integration 2>&1 | tail -3
rtk proxy with-rvm bin/rspec spec/domains/re_act/integration 2>&1 | tail -3
rtk proxy with-rvm bin/rspec spec/domains/re_act 2>&1 | tail -4
```

Expected: integration `42 examples, 0 failures` both times (40 prior + 2 new); full tree fails only `chat_job_spec.rb:75`.

- [ ] **Step 4: Commit**

```bash
rtk git add -A spec/cassettes
rtk git commit -m "✅ Re-record root smokes: root-side resolution, create path, restraint"
```

---

### Task 6: Docs and memory

**Files:**
- Modify: `app/domains/re_act/ARCHITECTURE.md`

**Interfaces:**
- Consumes: everything above
- Produces: documentation matching the shipped behavior

- [ ] **Step 1: Update ARCHITECTURE.md.**

(a) In the agent-tree mermaid, change the root node label to `AssistantAgent (root)<br/>deepseek-v4-pro<br/>tools: ask_user + scoped query · budget 2/run<br/>max_steps 8`.

(b) Replace the paragraph beginning `The root runs deepseek-v4-pro (adopted 2026-07-11...` — its resolution-split sentences — with:

```markdown
The root runs `deepseek-v4-pro` (adopted 2026-07-11 after a four-way live
comparison — see the comment above its `model` declaration); the four
leaves stay on mistral models (`mistral-small-latest`, analytics on
`mistral-large-latest`). The root resolves every customer/provider name to
a code ITSELF through a column-scoped query tool
(`customers(code, full_name)`, `providers(code, full_name, availability,
next_free_at)`) before delegating an action — the thin customers view is a
structural capability boundary (no contact columns, so staff lookup
questions must still route to clerk). Clerk keeps creation: a no-match on
an action becomes one clerk delegation to create, then the action proceeds
with the new code.
```

(c) In the query section's consumer list, change the `ClerkAgent`/`AnalyticsAgent` sentence's booking clause: `BookingAgent` scopes to `sessions` only (drop the "also carries providers for name→code resolution" sentence), and append: `AssistantAgent (root) carries column-scoped customers/providers views for name→code resolution.`

- [ ] **Step 2: Verify, lint, graphify**

```bash
rtk proxy with-rvm bin/rspec spec/domains/re_act/agents 2>&1 | tail -3
graphify update .
```

- [ ] **Step 3: Commit**

```bash
rtk git add app/domains/re_act/ARCHITECTURE.md
rtk git commit -m "📝 ARCHITECTURE.md: root-side name resolution via scoped query views"
```

- [ ] **Step 4: Record the measurement outcome** (session owner, not a subagent): append Task 4's live pass rates to the `mistral-small-prompt-sensitivity` project memory (it tracks root-model measurement history), noting the prompt wording measured and the date.
