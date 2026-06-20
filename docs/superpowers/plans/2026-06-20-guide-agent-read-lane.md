# GuideAgent Read-Lane Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `Assistant::GuideAgent` the single read-only lane — platform knowledge (`:meta`), live lookups (`:lookup`, new), and reports (`:report`) — so reports stop traversing the write pipeline.

**Architecture:** Give `GuideAgent` all read tools and route `:meta`/`:lookup`/`:report` to it from the `Orchestrator` (one mistral-small call each). `DispatchAgent` → `ActorAgent` stays the write lane and keeps its read tools for entity resolution; `:multi` keeps a slimmed report note so mixed write+read turns still work. This is an intent-routing split, not a tool-ownership split — read tools are shared by both agents.

**Tech Stack:** Rails, RSpec + FactoryBot + VCR (cassettes in `spec/cassettes/`), `ruby_llm` 1.14.1 (`RubyLLM::Agent`), ros-apartment multi-tenancy (tests run in the `acme-test-01` tenant).

## Global Constraints

- Ruby commands must be prefixed: `with-rvm bundle exec rspec …` (RVM is not auto-sourced).
- `# frozen_string_literal: true` at the top of every Ruby file; freeze constant values; prefer symbols for hash/default values.
- New LLM examples need VCR cassettes — record with `RERECORD_CASSETTES=1 with-rvm bundle exec rspec <file>` (requires API keys for `:mistral`). Recorded cassettes are committed.
- VCR LLM examples use `match_requests_on: %i[method uri]` and the existing cassette-name conventions (`assistant/<area>/<name>`).
- Run rubocop on changed Ruby files and fix offenses — **except** files where the change is AI-prompt heredoc text only (`guide_agent.rb`, `dispatch_agent.rb` prompt, `platform_knowledge.rb`): skip rubocop there per project preference.
- Do NOT commit or push without explicit user confirmation. Commit steps below stage the work and prepare a gitmoji message (see GITMOJI.md); actually running `git commit` waits for the user.
- Category symbols are the contract: `:customer_ops, :session_ops, :report, :lookup, :attendance_ops, :multi, :meta, :out_of_scope`.

---

## File Structure

- `app/domains/assistant/services/tool_registry.rb` — add `read_tools`; drop the `:report` category entry. (Task 1)
- `app/domains/assistant/services/guide_agent.rb` — add `tools` block + lookup/report instructions. (Task 2)
- `app/domains/assistant/services/category_classifier.rb` — add `:lookup` to `CATEGORIES` + prompt. (Task 3)
- `app/domains/assistant/services/category_centroids.rb` — add `:lookup` examples; move `find` phrasings. (Task 4)
- `app/domains/assistant/services/centroid_classifier.rb` — add `:lookup` to `INTENT_CATEGORIES`. (Task 4)
- `app/domains/assistant/services/orchestrator.rb` — route `:report`/`:lookup` through `run_guide`. (Task 5)
- `app/domains/assistant/services/dispatch_agent.rb` — trim `## Reports` to a multi-only note + sync comment. (Task 6)
- `app/domains/assistant/services/platform_knowledge.rb` — update SYNC comment. (Task 7)
- `app/domains/assistant/ARCHITECTURE.md` — document the read/write split. (Task 7)

---

## Task 1: ToolRegistry — `read_tools` accessor + drop `:report` entry

**Files:**
- Modify: `app/domains/assistant/services/tool_registry.rb`
- Test: `spec/domains/assistant/tool_registry_spec.rb`

**Interfaces:**
- Produces: `Assistant::ToolRegistry.read_tools -> Array<Class>` — every tool class whose `.read?` is true (`find_customer, find_provider, find_service, find_product, find_active_session, list_queue, list_available_providers, count_walk_ins_today, count_new_customers_today, orders_summary_today`).
- Consumed by Task 2 (`GuideAgent` tools block).

- [ ] **Step 1: Update the spec — replace the `:report` context, add `read_tools`**

In `spec/domains/assistant/tool_registry_spec.rb`, delete the entire `context "category :report"` block (lines 71-83 in the current file):

```ruby
    context "category :report" do
      it "returns 4 read tools regardless of gate (read-only category)" do
        [:closed, :open].each do |gate|
          tools = described_class.for(category: :report, gate: gate)
          expect(tools).to contain_exactly(
            Assistant::Tools::ListQueue,
            Assistant::Tools::CountWalkInsToday,
            Assistant::Tools::CountNewCustomersToday,
            Assistant::Tools::OrdersSummaryToday
          )
        end
      end
    end
```

Then add a new describe block after the existing `describe ".for"` block:

```ruby
  describe ".read_tools" do
    it "returns exactly the tool classes whose read? is true" do
      expect(described_class.read_tools).to contain_exactly(
        Assistant::Tools::FindCustomer,
        Assistant::Tools::FindProvider,
        Assistant::Tools::FindService,
        Assistant::Tools::FindProduct,
        Assistant::Tools::FindActiveSession,
        Assistant::Tools::ListQueue,
        Assistant::Tools::ListAvailableProviders,
        Assistant::Tools::CountWalkInsToday,
        Assistant::Tools::CountNewCustomersToday,
        Assistant::Tools::OrdersSummaryToday
      )
    end

    it "returns only read tools (no write/auto tools)" do
      expect(described_class.read_tools).to all(satisfy(&:read?))
    end
  end
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb -e read_tools`
Expected: FAIL with `NoMethodError: undefined method 'read_tools'`.

- [ ] **Step 3: Implement `read_tools` and remove the `:report` entry**

In `app/domains/assistant/services/tool_registry.rb`, delete the `report:` key from `CATEGORY_TOOLS` (lines 47-52):

```ruby
      report: %i[
        list_queue
        count_walk_ins_today
        count_new_customers_today
        orders_summary_today
      ],
```

Then add the accessor inside `module ToolRegistry` (e.g. just after `def for`):

```ruby
    def read_tools
      TOOL_CLASSES.values.select(&:read?)
    end
```

- [ ] **Step 4: Run the full registry spec to verify green**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb`
Expected: PASS (including the existing `:multi` "returns all 20 tools" example, which is unaffected).

- [ ] **Step 5: Rubocop the changed file**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/tool_registry.rb`
Expected: no offenses (fix any that appear).

- [ ] **Step 6: Stage and prepare commit (await user confirmation to commit)**

```bash
git add app/domains/assistant/services/tool_registry.rb spec/domains/assistant/tool_registry_spec.rb
# message: "♻️ Add ToolRegistry.read_tools and drop :report category entry"
```

---

## Task 2: GuideAgent — read tools + lookup/report instructions

**Files:**
- Modify: `app/domains/assistant/services/guide_agent.rb`
- Test: `spec/domains/assistant/guide_agent_spec.rb`

**Interfaces:**
- Consumes: `Assistant::ToolRegistry.read_tools` (Task 1).
- Produces: `Assistant::GuideAgent` answers `:meta` (knowledge, unchanged), `:lookup` (live entity reads), and `:report` (composed stats) — all read-only. `described_class.tools.call` returns the read tool classes.

- [ ] **Step 1: Write the failing wiring test**

Add to `spec/domains/assistant/guide_agent_spec.rb` (inside the existing `RSpec.describe Assistant::GuideAgent, :mistral do` block, after the existing examples):

```ruby
  it "exposes the read-only tool set" do
    expect(described_class.tools.call).to match_array(Assistant::ToolRegistry.read_tools)
  end

  it "includes the four report tools among its tools" do
    expect(described_class.tools.call).to include(
      Assistant::Tools::ListQueue,
      Assistant::Tools::CountWalkInsToday,
      Assistant::Tools::CountNewCustomersToday,
      Assistant::Tools::OrdersSummaryToday
    )
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb -e "read-only tool set"`
Expected: FAIL — `described_class.tools` returns `[]` (no tools declared yet), so `.call` raises `NoMethodError` on `[]`.

- [ ] **Step 3: Add the tools block and expand instructions**

Replace the body of `app/domains/assistant/services/guide_agent.rb` (keep the file header comment, class declaration, `chat_model`, `temperature`, `model`) with this `instructions` block plus a `tools` block:

```ruby
    instructions do
      <<~PROMPT
        You are the Care Connect staff assistant's guide and read-only desk.
        Staff ask you to (a) explain how the platform works, (b) look up the
        current state of a specific customer, provider, service, product,
        session, or the queue, and (c) pull operational reports. You only read
        and explain — you never write data and never confirm an action.

        ## General rules
        - Answer directly and concisely in GitHub-flavored markdown (short
          bullet lists, **bold** for key terms and codes).
        - For knowledge questions, use only facts from the Knowledge section
          below. If the answer isn't there, say you don't have that detail and
          point staff to what you DO cover or to the admin panel — never invent
          capabilities, fields, or rules.
        - You never perform, start, or promise an action, and you never ask
          staff to confirm anything. For deletes, refunds, exports, or payment
          capture, tell staff to use the admin panel.

        ## Lookups (live data)
        When staff ask about the current state of a specific entity ("is Alice
        free?", "what's Bob's phone?", "who's in the queue?"), call the matching
        read tool and narrate the result in one or two short sentences. Use
        entity codes (CXYZ, P-ABC, Qabc123, OABC1) where available. If a tool
        returns no match, say so plainly.

        ## Reports (live data)
        A report request asks for operational status or a stat ("report",
        "how's today going", "summary", "how many walk-ins?", "what's today's
        revenue?").

        For a FULL report (open-ended summary or "how's today going"), call all
        four read tools in any order — list_queue, count_walk_ins_today,
        count_new_customers_today, orders_summary_today — then format one bullet
        per metric:
          - **Queue** — N waiting (list names with codes if any)
          - **Walk-ins** — N today as of HH:MM
          - **New customers** — N today (mention at least one by name with code
            if returned)
          - **Revenue** — $X.XX today as of HH:MM
        Always write the literal phrase "new customer"/"new customers" (no
        hyphen). If a metric maps naturally to columns (e.g. a queue with
        name/provider/service), render a markdown table instead of a bullet.
        Express any duration in human-readable form ("just now", "2 min ago",
        "1 hr 5 min ago") — never raw seconds.

        After the bullets, append a concerns block (omit entirely if nothing to
        flag), raising a concern for each condition listed under "Report
        concerns" in the Knowledge section below. Format each concern with
        GitHub alert notation, one block per concern:
          > [!WARNING]
          > Carl (CAAA1) has been waiting 32 min — no provider assigned.

        For a SCOPED question (e.g. "how many walk-ins?"), call only the single
        relevant tool and answer as one markdown bullet (e.g.
        "• **Walk-ins** — 12 today as of 14:30"). Include "as of HH:MM" when
        freshness matters. If the result has multiple rows, use a markdown table.

        # Knowledge

        #{PlatformKnowledge::CONTENT}
      PROMPT
    end

    tools do
      Assistant::ToolRegistry.read_tools
    end
```

Also update the class doc comment at the top of the file to reflect the new role:

```ruby
  # Read-only desk. Answers staff questions about how the platform works
  # (grounded in PlatformKnowledge), performs live entity lookups, and composes
  # operational reports. It has only read tools and never writes or confirms.
```

- [ ] **Step 4: Run the wiring tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb -e "read-only tool set" -e "report tools"`
Expected: PASS.

- [ ] **Step 5: Confirm the knowledge regression still holds**

Run: `with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb:20`
Expected: PASS (`embeds the platform knowledge in its instructions` — `instructions.call` still includes `PlatformKnowledge::CONTENT`).

- [ ] **Step 6: Add VCR-backed behavioral tests (lookup, scoped stat, full report)**

Append to `spec/domains/assistant/guide_agent_spec.rb` inside the `:mistral` describe block:

```ruby
  it "answers a live lookup by calling a read tool",
    vcr: {
      cassette_name: "assistant/guide_agent/lookup_provider_free",
      match_requests_on: %i[method uri]
    } do
    create(:provider_profile, name: "Alice Cruz")
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("is Alice free?")

    expect(reply.content).to match(/alice/i)
  end

  it "answers a scoped stat with a single tool",
    vcr: {
      cassette_name: "assistant/guide_agent/scoped_walk_ins",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("how many walk-ins today?")

    expect(reply.content).to match(/walk-?in/i)
  end

  it "composes a full report from the read tools",
    vcr: {
      cassette_name: "assistant/guide_agent/full_report",
      match_requests_on: %i[method uri]
    } do
    guide = described_class.create_agent!(parent: chat)

    reply = guide.ask("how's today going?")

    expect(reply.content).to match(/queue/i)
    expect(reply.content).to match(/revenue/i)
  end
```

- [ ] **Step 7: Record the new cassettes**

Run: `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb`
Expected: examples PASS; new cassette files appear under `spec/cassettes/assistant/guide_agent/`. Then re-run without the env var to confirm replay:
`with-rvm bundle exec rspec spec/domains/assistant/guide_agent_spec.rb` → PASS.

> If mistral-small fails to compose all four tools for the full report (the accepted risk in the spec), tighten the report instructions and re-record. Do not change the model in this task.

- [ ] **Step 8: Stage and prepare commit (await user confirmation)**

```bash
git add app/domains/assistant/services/guide_agent.rb spec/domains/assistant/guide_agent_spec.rb spec/cassettes/assistant/guide_agent/
# message: "✨ Give GuideAgent read tools, lookups, and reports"
```

(Skip rubocop — this change is prompt heredoc text plus a one-line tools block.)

---

## Task 3: Classifier — add `:lookup` category + prompt

**Files:**
- Modify: `app/domains/assistant/services/category_classifier.rb`
- Test: `spec/domains/assistant/category_classifier_spec.rb`

**Interfaces:**
- Produces: `Assistant::CategoryClassifier::CATEGORIES` includes `:lookup`; `find`/single-entity-state questions classify as `:lookup`; create/update/queue/finish still classify to their ops category.
- Consumed by Task 5 (orchestrator routing) and Task 4 (centroids share the symbol).

- [ ] **Step 1: Update the CATEGORIES assertion**

In `spec/domains/assistant/category_classifier_spec.rb`, change the `CATEGORIES` example (lines 6-12):

```ruby
  describe "CATEGORIES" do
    it "contains the eight category symbols" do
      expect(described_class::CATEGORIES).to contain_exactly(
        :customer_ops, :session_ops, :report, :lookup, :attendance_ops, :multi, :meta, :out_of_scope
      )
    end
  end
```

- [ ] **Step 2: Move `find`/`who's waiting` cases to `:lookup` and add lookup cases**

In the centroid-first routing block (the `{ … }.each` at lines 19-33), change the `"find Bob"` mapping:

```ruby
        "find Bob" => :lookup,
```

In the LLM-fallback `cases` hash (lines 56-74), change these two entries and add two lookup entries:

```ruby
      "find Bob" => :lookup,
      "who's waiting?" => :lookup,
      "is Alice free?" => :lookup,
      "what's Bob's phone?" => :lookup,
```

(Leave `"add John Smith" => :customer_ops`, `"update Alice's phone" => :customer_ops`, `"walk-in John with Alice" => :session_ops`, `"queue Carl" => :session_ops`, `"finish session S-ABC" => :session_ops`, and all `:report` rows unchanged.)

- [ ] **Step 3: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb -e CATEGORIES`
Expected: FAIL — `CATEGORIES` does not yet include `:lookup`.

- [ ] **Step 4: Add `:lookup` to CATEGORIES and the prompt**

In `app/domains/assistant/services/category_classifier.rb`, line 5:

```ruby
    CATEGORIES = %i[customer_ops session_ops report lookup attendance_ops multi meta out_of_scope].freeze
```

In `SYSTEM_PROMPT`, replace the `customer_ops` example list so `find` moves to lookup, and add a `:lookup` section. Change the `customer_ops` bullet (lines 10-12) to:

```
      - customer_ops:  Create or update customers.
                       Examples: "add John", "update Alice's phone"
```

Add a new bullet immediately after the `report` bullet (after line 20):

```
      - lookup:        Read-only questions about the CURRENT STATE of ONE
                       specific entity — a customer, provider, service, product,
                       session, or the queue. No aggregation, no writes.
                       Examples: "find Bob", "look up customer John",
                                 "is Alice free?", "what's Bob's phone?",
                                 "who's in the queue?", "who's waiting?"
```

In the `session_ops` bullet, remove "who's waiting?" from its examples (it is now `:lookup`); keep the queue/session/finish examples. In the `multi` bullet, add `:lookup` to the span description:

```
      - multi:         Spans two or more of customer_ops, session_ops, lookup,
                       or report.
```

Add a disambiguation line under the existing `meta` disambiguation examples (after line 46):

```
                         "find customer Bob" -> lookup
                         "update Bob's phone" -> customer_ops
```

- [ ] **Step 5: Run the non-VCR examples to verify CATEGORIES passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb -e CATEGORIES -e "centroid-first"`
Expected: PASS (the centroid-first block stubs `CentroidClassifier.classify`, so it does not need cassettes).

- [ ] **Step 6: Record cassettes for the changed/new LLM-fallback cases**

The renamed/added cases need cassettes (cassette name embeds the expected category):
`assistant/category_classifier/lookup_find-bob`, `lookup_who-s-waiting`, `lookup_is-alice-free`, `lookup_what-s-bob-s-phone`.

Run: `RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/category_classifier_spec.rb`
Expected: all PASS; confirm the four `:lookup` cases classify correctly and the unchanged ops/report/meta cases do NOT regress. Re-run without the env var to verify replay.

> If a `:lookup` phrase misclassifies, sharpen the `:lookup` vs `:customer_ops`/`:session_ops` boundaries in the prompt and re-record. The no-regression of write/report/meta cases is the gate.

- [ ] **Step 7: Rubocop + stage**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/category_classifier.rb` (this file mixes code + prompt; the code change to `CATEGORIES` warrants the check).

```bash
git add app/domains/assistant/services/category_classifier.rb spec/domains/assistant/category_classifier_spec.rb spec/cassettes/assistant/category_classifier/
# message: "✨ Add :lookup classifier category for read-only intents"
```

---

## Task 4: Centroids — `:lookup` examples + INTENT_CATEGORIES

**Files:**
- Modify: `app/domains/assistant/services/category_centroids.rb`
- Modify: `app/domains/assistant/services/centroid_classifier.rb`
- Test: `spec/domains/assistant/category_centroids_spec.rb`

**Interfaces:**
- Consumes: the `:lookup` symbol (Task 3).
- Produces: `CategoryCentroids::EXAMPLES[:lookup]` exists; `CentroidClassifier::INTENT_CATEGORIES` includes `:lookup`, so the centroid fast-path can return `:lookup`.

- [ ] **Step 1: Update the centroid EXAMPLES key assertions**

In `spec/domains/assistant/category_centroids_spec.rb`, update both `contain_exactly` lists (lines 8-10 and 71-73) to include `:lookup`:

```ruby
        :customer_ops, :session_ops, :report, :lookup, :attendance_ops, :meta, :affirmative, :negative
```

Add an inclusion test after the existing `:meta` example test (after line 23):

```ruby
    it "includes single-entity lookup phrasings in :lookup examples" do
      expect(described_class::EXAMPLES[:lookup]).to include("find Bob")
    end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_centroids_spec.rb -e EXAMPLES`
Expected: FAIL — `:lookup` key missing.

- [ ] **Step 3: Add the `:lookup` centroid and move `find` phrasings**

In `app/domains/assistant/services/category_centroids.rb`:

Remove the `find`/lookup phrasings from `customer_ops` (currently lines 8-19) so it reads:

```ruby
      customer_ops: [
        "add John Smith",
        "create a new customer",
        "update Alice's phone number",
        "edit customer Maria",
        "register new patient",
        "new customer",
        "customer details"
      ].freeze,
```

Remove `"who's waiting"` and `"show waiting list"` from `session_ops` (they become lookups), leaving the queue/session/provider phrasings.

Add a new `lookup:` key (place it right after the `report:` array):

```ruby
      lookup: [
        "find Bob",
        "search for Alice",
        "look up customer John",
        "is Alice free",
        "is provider Alice available",
        "what's Bob's phone number",
        "who's in the queue",
        "who's waiting",
        "show the waiting list",
        "show me Bob's details"
      ].freeze,
```

- [ ] **Step 4: Add `:lookup` to the centroid classifier's intent list**

In `app/domains/assistant/services/centroid_classifier.rb`, line 7:

```ruby
    INTENT_CATEGORIES    = %i[customer_ops session_ops report lookup attendance_ops meta].freeze
```

- [ ] **Step 5: Run both centroid specs to verify green**

Run: `with-rvm bundle exec rspec spec/domains/assistant/category_centroids_spec.rb spec/domains/assistant/centroid_classifier_spec.rb`
Expected: PASS. (`centroid_classifier_spec` is driven by `EXAMPLES.keys` and dynamic `.index(...)`, so the new key needs no edits there.)

- [ ] **Step 6: Rubocop + stage**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/category_centroids.rb app/domains/assistant/services/centroid_classifier.rb`

```bash
git add app/domains/assistant/services/category_centroids.rb app/domains/assistant/services/centroid_classifier.rb spec/domains/assistant/category_centroids_spec.rb
# message: "✨ Add :lookup centroid examples and intent category"
```

---

## Task 5: Orchestrator — route `:report`/`:lookup` through the guide path

**Files:**
- Modify: `app/domains/assistant/services/orchestrator.rb:71-81`
- Test: `spec/domains/assistant/orchestrator_flows_spec.rb`

**Interfaces:**
- Consumes: classifier returns `:report`/`:lookup`/`:meta` (Tasks 3-4); `run_guide` / `resolve_guide_chat` (existing in `orchestrator.rb:220-238`); `GuideAgent` read tools (Task 2).
- Produces: read categories answer via a single `GuideAgent` call with no `DispatchAgent`/`ActorAgent` invocation; read turns do not close an open write dispatch.

- [ ] **Step 1: Write failing routing tests**

Add a new describe block to `spec/domains/assistant/orchestrator_flows_spec.rb` (mirror the existing "Meta classification" block at lines 609-644):

```ruby
  describe "Read-lane routing (lookup + report)" do
    %i[lookup report].each do |category|
      it "routes :#{category} to GuideAgent without a DispatchAgent" do
        allow(Assistant::CategoryClassifier).to receive(:classify).and_return(category)
        fake_reply = instance_double("RubyLLM::Message", content: "Here are the numbers.")
        allow_any_instance_of(Assistant::GuideAgent).to receive(:ask).and_return(fake_reply)

        expect do
          Assistant::Orchestrator.new(chat: chat).call(message: "how's today going?")
        end.not_to change { chat.children.where(agent: Assistant::DispatchAgent.name).count }

        msg = chat.reload.messages.where(role: "assistant").last
        expect(msg.status).to eq("done")
        expect(msg.resolve_text).to match(/numbers/i)
      end
    end

    it "answers a read aside without closing an open write dispatch" do
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:report)
      fake_reply = instance_double("RubyLLM::Message", content: "All good.")
      allow_any_instance_of(Assistant::GuideAgent).to receive(:ask).and_return(fake_reply)

      Assistant::Orchestrator.new(chat: chat).call(message: "how's today going?")

      expect(dispatch.reload.status_open?).to be true
    end
  end
```

- [ ] **Step 2: Run to verify failure**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Read-lane routing"`
Expected: FAIL — `:report`/`:lookup` currently fall through to `resolve_chat_dispatch`, creating a `DispatchAgent` child (the `not_to change` assertion fails) and calling the real DeepSeek path.

- [ ] **Step 3: Route the read categories to `run_guide`**

In `app/domains/assistant/services/orchestrator.rb`, replace the `:meta` branch (lines 78-81):

```ruby
      # :meta is a conversational aside — intentionally does NOT close an open
      # dispatch so staff can ask "how does X work?" mid-flow and then resume.
      # Contrast with :out_of_scope, which terminates the dispatch entirely.
      return run_guide(message: message) if category == :meta
```

with:

```ruby
      # The read lane (:meta knowledge, :lookup live entity reads, :report
      # stats) is answered by GuideAgent in a single call. These are
      # conversational asides — they intentionally do NOT close an open write
      # dispatch, so staff can ask "how's today going?" mid-flow and resume.
      # Contrast with :out_of_scope, which terminates the dispatch entirely.
      return run_guide(message: message) if %i[meta lookup report].include?(category)
```

- [ ] **Step 4: Run the new tests + the existing Meta block to verify green**

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Read-lane routing" -e "Meta classification"`
Expected: PASS.

- [ ] **Step 5: Rubocop + stage**

Run: `with-rvm bundle exec rubocop app/domains/assistant/services/orchestrator.rb`

```bash
git add app/domains/assistant/services/orchestrator.rb spec/domains/assistant/orchestrator_flows_spec.rb
# message: "✨ Route :lookup and :report to the GuideAgent read lane"
```

---

## Task 6: DispatchAgent — trim `## Reports` to a multi-only note

**Files:**
- Modify: `app/domains/assistant/services/dispatch_agent.rb` (the `## Reports / status` section at ~518-554; the SYNC NOTE at lines 5-8)
- Test: re-run existing dispatch/multi flows (no new behavior).

**Interfaces:**
- Consumes: nothing new. `:multi` still routes to `DispatchAgent` and keeps its report tools (`CATEGORY_TOOLS[:multi]`, untouched).
- Produces: pure `:report` no longer documented as a DispatchAgent responsibility; multi report composition still instructed.

- [ ] **Step 1: Replace the standalone `## Reports / status` section with a multi-scoped note**

In `app/domains/assistant/services/dispatch_agent.rb`, replace the full `## Reports / status` section (from `## Reports / status` through the end of the SCOPED-question paragraph) with a short multi-only note:

```
        ## Reports inside a multi request

        Pure report requests are handled by the GuideAgent read lane and never
        reach you. You only compose a report as PART OF a :multi turn (e.g.
        "create Bob and give me today's stats").

        For the report half of a multi turn, instruct ActorAgent to call the
        relevant read tools (list_queue, count_walk_ins_today,
        count_new_customers_today, orders_summary_today) and format one markdown
        bullet per metric, using the literal phrase "new customer"/"new
        customers". Raise a concern (GitHub > [!WARNING] alert) when a customer
        has waited more than 20 minutes, the queue has 5 or more people, revenue
        is $0 past 10:00 AM, or there are no walk-ins past noon.
```

- [ ] **Step 2: Update the SYNC NOTE comment**

Change the comment at the top of `dispatch_agent.rb` (lines 5-8) to name all three mirrors:

```ruby
  # SYNC NOTE: the report concern thresholds and the cashier requirement in the
  # prompt below are mirrored in Assistant::PlatformKnowledge
  # (services/platform_knowledge.rb) and in Assistant::GuideAgent's report
  # instructions (services/guide_agent.rb), which together own the read-lane
  # report behaviour. If you change a threshold in one place, update all three.
```

- [ ] **Step 3: Verify the multi end-to-end flow still passes**

Find the multi cassette/flow in `spec/domains/assistant/orchestrator_flows_spec.rb` (search for `:multi` or "and queue" / "stats"). Run the relevant example(s):

Run: `with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb`
Expected: PASS. If a multi+report example replays against a cassette recorded with the old prompt and now diverges, re-record it:
`RERECORD_CASSETTES=1 with-rvm bundle exec rspec spec/domains/assistant/orchestrator_flows_spec.rb -e multi`

- [ ] **Step 4: Stage (skip rubocop — prompt heredoc text only)**

```bash
git add app/domains/assistant/services/dispatch_agent.rb spec/cassettes/
# message: "♻️ Scope DispatchAgent report instructions to :multi only"
```

---

## Task 7: Knowledge sync comment + ARCHITECTURE docs

**Files:**
- Modify: `app/domains/assistant/services/platform_knowledge.rb` (SYNC NOTE, lines 6-11)
- Modify: `app/domains/assistant/ARCHITECTURE.md` (GuideAgent row + flow)
- Test: `spec/domains/assistant/platform_knowledge_spec.rb` (re-run; content unchanged)

**Interfaces:** Documentation only — no behavior change.

- [ ] **Step 1: Update the PlatformKnowledge SYNC NOTE**

In `app/domains/assistant/services/platform_knowledge.rb`, extend the SYNC comment to name the GuideAgent report instructions and DispatchAgent multi note as the two mirrors of the concern thresholds:

```ruby
  # SYNC NOTE: the business-rule numbers below (report concern thresholds,
  # cashier requirement) are the canonical copy for the GuideAgent read lane,
  # which reads them from CONTENT. They are also mirrored in the DispatchAgent
  # prompt (services/dispatch_agent.rb — "## Reports inside a multi request"
  # and "## Cashier requirement"). If you change a threshold here, update the
  # DispatchAgent mirror too.
```

- [ ] **Step 2: Update ARCHITECTURE.md**

In `app/domains/assistant/ARCHITECTURE.md`, update the `Assistant::GuideAgent` row (line 84) to describe the read lane:

```
| `Assistant::GuideAgent` | `RubyLLM::Agent` subclass — read-only lane. Model `mistral-small-latest`. Answers `:meta` (platform knowledge from `Assistant::PlatformKnowledge`), `:lookup` (live entity reads), and `:report` (stats composed from the four read tools). Has only read tools; never writes or confirms. The `Orchestrator` routes `:meta`, `:lookup`, and `:report` to it. |
```

Add a one-line note where the orchestrator pipeline / categories are documented that `:report` no longer traverses `DispatchAgent` → `ActorAgent` (find the section describing the orchestrator flow and add: "Read categories (`:meta`, `:lookup`, `:report`) are answered by `GuideAgent` in a single call and do not open a dispatch.").

- [ ] **Step 3: Re-run the knowledge spec**

Run: `with-rvm bundle exec rspec spec/domains/assistant/platform_knowledge_spec.rb`
Expected: PASS (content unchanged).

- [ ] **Step 4: Stage (no rubocop — comment + markdown)**

```bash
git add app/domains/assistant/services/platform_knowledge.rb app/domains/assistant/ARCHITECTURE.md
# message: "📝 Document GuideAgent read lane and threshold sync"
```

---

## Final verification

- [ ] **Run the whole assistant suite**

Run: `with-rvm bundle exec rspec spec/domains/assistant`
Expected: all PASS (LLM examples replay from committed cassettes).

- [ ] **Update the graph (per CLAUDE.md) and report**

Run: `graphify update .`
Then summarize: files changed, new `:lookup` category, report moved off the write pipeline, and any cassettes recorded.

---

## Self-Review

**Spec coverage:**
- Intent-routing-not-tool-ownership → Task 1 keeps read tools in `TOOL_CLASSES` (shared); DispatchAgent categories keep their `find_*` entries (untouched). ✓
- `ToolRegistry.read_tools` + drop `:report` → Task 1. ✓
- GuideAgent tools + report/lookup instructions, mistral-small, temp 0.3 → Task 2. ✓
- `:lookup` category + prompt + `find` move → Task 3. ✓
- `:lookup` centroids + `INTENT_CATEGORIES` → Task 4. ✓
- Orchestrator routes `:report`/`:lookup` to guide; reads are asides that don't close a dispatch → Task 5. ✓
- DispatchAgent `## Reports` trimmed to multi-only + sync comment; multi keeps report tools → Task 6. ✓
- PlatformKnowledge sync comment + ARCHITECTURE → Task 7. ✓
- Testing (GuideAgent report/scoped/lookup; classifier separation + no-regression; orchestrator routing + aside; multi end-to-end) → Tasks 2, 3, 5, 6. ✓

**Placeholder scan:** No TBD/TODO; every code step shows exact code; cassette names and run commands are explicit. ✓

**Type/name consistency:** `read_tools` (Task 1) is referenced identically in Task 2's `tools` block and assertions; `described_class.tools.call` matches the confirmed `RubyLLM::Agent.tools(&block)` API; category symbol `:lookup` is identical across Tasks 3-5; `CATEGORY_TOOLS[:report]` removed in Task 1 is not referenced by any later task (compute_allowed_writes only runs for write categories). ✓
