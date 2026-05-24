# Care Connect v2 — Daily Overview Intent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a new `:overview` intent that produces a daily operational dashboard via chat — waiting customers, walk-in volume, new customer trends vs 7-day average, and order summary.

**Architecture:** One new module (`Assistant::AI::Overview`) with deterministic AR queries + LLM-narrated string output + deterministic fallback. Router short-circuit (like `:out_of_scope`), no agent in `TASK_MAP`. Read-only — never touches `ai_session`.

**Tech Stack:** Ruby 3.x · Rails 8 · `ruby_llm` (Mistral Small) · `RubyLLM::Schema` · RSpec + VCR.

**Source spec:** `docs/superpowers/specs/2026-05-17-care-connect-v2-daily-overview-design.md`

**Conventions** (carried from Plans 1-4 + Phase 9):
- `with-rvm bin/rspec <path>` — RVM required.
- VCR cassettes recorded inline by the subagent.
- No `git commit` — user reviews and commits.
- `rtk` prefix for git/grep commands.

---

## File Map

### New files

| Path | Responsibility |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/overview.rb` | Module with `.report`, `.collect_data`, `.narrate`, `.data_fallback`, and four `*_block` query methods + the `NarrativeSchema` |
| `spec/ai_agents/assistant/ai/overview_spec.rb` | 8 examples covering all three method seams |
| `spec/cassettes/assistant/ai/overview/narrate_busy_day.yml` | One VCR cassette for the LLM narration spec |

### Modified files

| Path | Change |
|---|---|
| `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb` | Add `:overview` to `INTENTS` + one intent-semantics line in `SYSTEM_PROMPT` |
| `app/domains/assistant/ai_agents/assistant/ai/router.rb` | Add `when :overview` branch in `dispatch` |
| `spec/ai_agents/assistant/ai/router_spec.rb` | Append one integration example for `:overview` dispatch |

---

## Resolved API contracts (verified before plan-writing)

- `Calendar::Event` status enum: `:upcoming` (queued), `:cancelled`, `:occured`, `:in_session`, `:tentative`. Confirmed from Plan 1 audit.
- `Calendar::Event#customer_code` and `#customer_full_name` — instance methods that delegate to the polymorphic customer association. Confirmed from Plan 1 audit.
- `Calendar::Event#waiting_since` returns `created_at.iso8601` (string). We use `event.created_at` directly for the elapsed-minute calculation — same semantic, less parsing.
- `Customer::Record` has standard `created_at`. No `:created_via_walk_in` flag exists — walk-in detection happens via the event's status.
- `Commerce::Order` has `status` enum (`draft → pending → confirmed → in_progress → checking_out → completed`) and standard `created_at`. Verified from Phase 9 audit.
- `Commerce::OrderItem` columns include `unit_price_cents` (integer), `unit_price_currency` (string), `unit_qty` (integer). Verified via `bin/rails runner` before plan-writing.
- The `commerce_order_items` table has `order_id` (FK). Standard `has_many :line_items` association on `Commerce::Order` (used in Plans 1-3).
- Multi-tenancy: `ChatAskJob` already wraps work in `organization.switch`. Queries run in the right schema automatically.

---

## Task list

### Task 1: `Overview.collect_data` + AR query specs

Land the deterministic data layer first. No LLM. Five unit specs cover all four data blocks + a zero-data baseline.

**Files:**
- Create: `app/domains/assistant/ai_agents/assistant/ai/overview.rb`
- Create: `spec/ai_agents/assistant/ai/overview_spec.rb`

#### Steps

- [ ] **Step 1: Write the failing spec.**

  Create `spec/ai_agents/assistant/ai/overview_spec.rb`:
  ```ruby
  # frozen_string_literal: true

  require "rails_helper"

  RSpec.describe Assistant::AI::Overview, ".collect_data" do
    let!(:provider) { create(:provider_profile) }

    it "counts waiting customers and their wait times" do
      juan = create(:customer_record, name: "Juan Dela Cruz")
      Calendar::Event.enqueue!(customer: juan, provider: provider)

      data = described_class.collect_data(double)

      expect(data[:waiting][:count]).to eq(1)
      expect(data[:waiting][:longest_wait_minutes]).to eq(0)  # just created
      expect(data[:waiting][:customers].first).to include(
        name: "Juan Dela Cruz",
        waiting_for_minutes: 0
      )
    end

    it "counts today's walk-ins (in_session or occured, today)" do
      customer = create(:customer_record)
      service  = create(:catalog_service, price: Money.new(250_00))
      Assistant::AI::SessionOrchestrator.start!(
        customer: customer, provider: provider, services: [service]
      )

      expect(described_class.collect_data(double)[:walk_ins_today]).to eq(1)
    end

    it "compares today's new customers to the last-7-day average" do
      create(:customer_record)  # today
      travel_to 3.days.ago do
        4.times { create(:customer_record) }
      end

      data = described_class.collect_data(double)
      expect(data[:new_customers][:today]).to eq(1)
      expect(data[:new_customers][:last_7_days_avg]).to eq(0.6)  # 4 / 7
    end

    it "summarises today's orders by status and total cents" do
      customer = create(:customer_record)
      service  = create(:catalog_service, price: Money.new(250_00))
      Assistant::AI::SessionOrchestrator.start!(
        customer: customer, provider: provider, services: [service]
      )

      data = described_class.collect_data(double)
      expect(data[:orders][:today_count]).to eq(1)
      expect(data[:orders][:by_status]).to include("in_progress" => 1)
      expect(data[:orders][:total_revenue_cents]).to eq(25_000)
    end

    it "returns zero-shaped data when there's no activity" do
      data = described_class.collect_data(double)
      expect(data[:waiting][:count]).to eq(0)
      expect(data[:waiting][:longest_wait_minutes]).to eq(0)
      expect(data[:waiting][:customers]).to eq([])
      expect(data[:walk_ins_today]).to eq(0)
      expect(data[:new_customers][:today]).to eq(0)
      expect(data[:new_customers][:last_7_days_avg]).to eq(0.0)
      expect(data[:orders][:today_count]).to eq(0)
      expect(data[:orders][:by_status]).to eq({})
      expect(data[:orders][:total_revenue_cents]).to eq(0)
    end
  end
  ```

- [ ] **Step 2: Run; confirm fail** with `uninitialized constant Assistant::AI::Overview`.
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/overview_spec.rb
  ```

- [ ] **Step 3: Implement `Overview` with only `collect_data` and its sub-methods.**

  Create `app/domains/assistant/ai_agents/assistant/ai/overview.rb`:
  ```ruby
  # frozen_string_literal: true

  module Assistant
    module AI
      # Daily operational summary — reads counts and aggregates from the DB
      # and returns a narrative string. Read-only; no SessionStore writes.
      module Overview
        def self.collect_data(_chat)
          {
            date:           Time.zone.today.iso8601,
            waiting:        waiting_block,
            walk_ins_today: walk_ins_block,
            new_customers:  new_customers_block,
            orders:         orders_block
          }
        end

        def self.waiting_block
          events = Calendar::Event
                     .where(status: :upcoming)
                     .includes(:customer)
                     .order(:created_at)

          customers = events.map do |event|
            waited_seconds = (Time.zone.now - event.created_at).to_i
            {
              code:                event.customer_code,
              name:                event.customer_full_name,
              waiting_for_minutes: waited_seconds / 60
            }
          end

          longest = customers.map { |c| c[:waiting_for_minutes] }.max || 0

          {
            count:                customers.size,
            longest_wait_minutes: longest,
            customers:            customers
          }
        end

        def self.walk_ins_block
          Calendar::Event
            .where(created_at: Time.zone.now.all_day)
            .where(status: [:in_session, :occured])
            .count
        end

        def self.new_customers_block
          today_count = Customer::Record
                          .where(created_at: Time.zone.now.all_day)
                          .count

          last_7d_count = Customer::Record
                            .where(
                              created_at: 7.days.ago.beginning_of_day..1.day.ago.end_of_day
                            )
                            .count

          {
            today:           today_count,
            last_7_days_avg: (last_7d_count / 7.0).round(1)
          }
        end

        def self.orders_block
          today  = Commerce::Order.where(created_at: Time.zone.now.all_day)
          status = today.group(:status).count
          cents  = today
                     .joins(:line_items)
                     .sum("commerce_order_items.unit_price_cents * commerce_order_items.unit_qty")

          {
            today_count:         today.count,
            by_status:           status,
            total_revenue_cents: cents
          }
        end
      end
    end
  end
  ```

- [ ] **Step 4: Run; confirm green.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/overview_spec.rb
  ```
  Expected: 5 examples, 0 failures.

- [ ] **Step 5: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::Overview'
  ```

- [ ] **Step 6: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/overview.rb \
          spec/ai_agents/assistant/ai/overview_spec.rb
  ```

#### Critical constraints

- **DO NOT run `git commit`.** The user reviews and commits.
- **Use `with-rvm` for Ruby commands.**
- **Use `rtk` prefix for git/grep commands.**
- TDD: spec → fail → impl → green.
- Each query is one method. Don't merge them — readability matters here.

---

### Task 2: `Overview.narrate` + LLM layer (cassette recorded inline)

Add the LLM narration layer + deterministic fallback. Append three specs to `overview_spec.rb`.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/overview.rb`
- Modify: `spec/ai_agents/assistant/ai/overview_spec.rb`
- Create: `spec/cassettes/assistant/ai/overview/narrate_busy_day.yml`

#### Steps

- [ ] **Step 1: Append the three new spec contexts.**

  Add to `spec/ai_agents/assistant/ai/overview_spec.rb` (before the final `end`):

  ```ruby
  RSpec.describe Assistant::AI::Overview, ".narrate" do
    let(:data) do
      {
        date: "2026-05-17",
        waiting: {
          count: 3,
          longest_wait_minutes: 28,
          customers: [
            { code: "C-JDC", name: "Juan Dela Cruz", waiting_for_minutes: 28 },
            { code: "C-MRA", name: "Maria Santos",   waiting_for_minutes: 12 },
            { code: "C-PED", name: "Pedro Reyes",    waiting_for_minutes: 5 }
          ]
        },
        walk_ins_today: 7,
        new_customers: { today: 5, last_7_days_avg: 3.2 },
        orders: {
          today_count: 12,
          by_status: { "in_progress" => 3, "checking_out" => 2, "completed" => 7 },
          total_revenue_cents: 4_250_000
        }
      }
    end

    it "returns the LLM-provided narrative when parsing succeeds" do
      chat = instance_double(RubyLLM::Chat)
      resp = instance_double(
        RubyLLM::Message,
        content: { narrative: "3 customers waiting — Juan has been there 28 minutes." }.to_json
      )
      allow(RubyLLM).to receive(:chat).and_return(chat)
      allow(chat).to receive(:with_schema).and_return(chat)
      allow(chat).to receive(:add_message)
      allow(chat).to receive(:ask).and_return(resp)

      expect(described_class.narrate(data)).to include("3 customers waiting")
    end

    it "falls back to the deterministic template on JSON parse failure" do
      chat = instance_double(RubyLLM::Chat)
      resp = instance_double(RubyLLM::Message, content: "not json at all")
      allow(RubyLLM).to receive(:chat).and_return(chat)
      allow(chat).to receive(:with_schema).and_return(chat)
      allow(chat).to receive(:add_message)
      allow(chat).to receive(:ask).and_return(resp)

      result = described_class.narrate(data)
      expect(result).to include("Waiting: 3", "Walk-ins today: 7", "₱42,500.00")
    end

    it "narrates real data (VCR — recorded inline)",
       vcr: { cassette_name: "assistant/ai/overview/narrate_busy_day" } do
      result = described_class.narrate(data)

      # Verbatim numbers must appear
      expect(result).to match(/3/).and match(/28/).and match(/5/).and match(/12/)
      # No paraphrasing
      expect(result.downcase).not_to include("handful", "around", "approximately")
    end
  end
  ```

- [ ] **Step 2: Run; confirm the two stubbed tests fail and the VCR one fails for cassette-missing.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/overview_spec.rb -e ".narrate" 2>&1 | tail -10
  ```
  Expected: 3 failures — `NoMethodError: undefined method 'narrate' for Assistant::AI::Overview:Module` (or similar).

- [ ] **Step 3: Add `narrate`, the `NarrativeSchema`, the system prompt, and `data_fallback` to `overview.rb`.**

  Open `app/domains/assistant/ai_agents/assistant/ai/overview.rb`. Insert these methods inside `module Overview`, after the existing query methods (and before the final `end` that closes the module).

  Also add a `require "json"` at the top if not already present.

  First, the schema (place above the `def self.collect_data` line, inside the module):
  ```ruby
        class NarrativeSchema < RubyLLM::Schema
          string :narrative,
            description: "3-5 sentence operational summary written for a busy salon manager. Plain text, no markdown.",
            required: true
        end

        SYSTEM_PROMPT = <<~PROMPT.freeze
          You are summarizing a salon's daily operations for a busy manager who is
          glancing at their chat. The user just asked "how's today going?" and you
          receive an exact data snapshot below.

          Write a 3-5 sentence summary that:
            1. States the headline numbers VERBATIM. Do not paraphrase counts.
               "5 new customers" not "a handful". "₱42,500 in orders" not "around
               forty thousand".
            2. Flags anything notable:
               - Wait times over 20 minutes
               - Today's new customers above or below the 7-day average by >50%
               - Empty queue or zero orders today
               - High in_progress order count (>5) suggesting busy floor
            3. Uses an informational tone. No greetings, no closing pleasantries.
               No emoji. No markdown. Plain text only.
            4. Mentions monetary totals in pesos (₱) — convert the cents value
               provided.

          If the data is essentially zero (no waiting, no walk-ins, no orders),
          say so in one sentence.

          Output JSON with a single key "narrative" whose value is the summary.
        PROMPT
  ```

  Then append the public methods after `orders_block`:
  ```ruby
        def self.report(chat)
          narrate(collect_data(chat))
        end

        def self.narrate(data)
          chat = RubyLLM.chat(
            model:               "mistral-small-latest",
            provider:            :mistral,
            assume_model_exists: true
          )
          chat.add_message(role: :system, content: SYSTEM_PROMPT)
          raw    = chat.with_schema(NarrativeSchema).ask("Data: #{data.to_json}").content
          parsed = raw.is_a?(String) ? JSON.parse(raw) : raw

          parsed["narrative"].presence || data_fallback(data)
        rescue JSON::ParserError, StandardError
          data_fallback(data)
        end

        def self.data_fallback(data)
          pesos   = data[:orders][:total_revenue_cents].to_i / 100.0
          longest = data[:waiting][:longest_wait_minutes]

          [
            "Today (#{data[:date]}):",
            "  • Waiting: #{data[:waiting][:count]} (longest #{longest}m)",
            "  • Walk-ins today: #{data[:walk_ins_today]}",
            "  • New customers: #{data[:new_customers][:today]} today vs " \
              "#{data[:new_customers][:last_7_days_avg]}/day last 7 days avg",
            "  • Orders: #{data[:orders][:today_count]} today (₱#{format('%.2f', pesos)})"
          ].join("\n")
        end
  ```

  Also add `require "json"` at the top of the file (line 2, after `frozen_string_literal`).

- [ ] **Step 4: Run the two stubbed tests.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/overview_spec.rb -e "LLM-provided narrative\|deterministic template"
  ```
  Expected: 2 examples, 0 failures.

- [ ] **Step 5: Record the VCR cassette inline.**
  ```bash
  RERECORD_CASSETTES=1 with-rvm bin/rspec spec/ai_agents/assistant/ai/overview_spec.rb -e "VCR" 2>&1 | tail -10
  ```

  Verify the cassette is at `spec/cassettes/assistant/ai/overview/narrate_busy_day.yml`. If the LLM produces flaky output on first call (e.g. assertion fails because it paraphrased), re-run once. Mistral occasionally drifts on first vs second call.

  If after a re-record the assertions still fail because the LLM paraphrased ("approximately 5"), the prompt may need a stronger constraint. Most likely first run will pass.

- [ ] **Step 6: Verify autoload.**
  ```bash
  with-rvm bin/rails runner 'puts Assistant::AI::Overview.respond_to?(:report); puts Assistant::AI::Overview.respond_to?(:narrate)'
  ```
  Both should print `true`.

- [ ] **Step 7: Run the full Overview spec suite to confirm all 8 examples pass.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/overview_spec.rb 2>&1 | tail -10
  ```
  Expected: 8 examples, 0 failures.

- [ ] **Step 8: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/overview.rb \
          spec/ai_agents/assistant/ai/overview_spec.rb \
          spec/cassettes/assistant/ai/overview/narrate_busy_day.yml
  ```

#### Critical constraints

- **DO NOT run `git commit`.**
- **Use `with-rvm` for Ruby commands.**
- **Cassette MUST be recorded inline** as part of this task.
- The `narrate` method swallows ALL standard errors and falls back. This is intentional — production must never fail to respond to `:overview` because of an LLM hiccup.

---

### Task 3: Wire `:overview` into IntentClassifier + Router + integration spec

Surface-level changes — one INTENTS line, one prompt line, one Router branch, one router spec. Then a full-suite sanity check.

**Files:**
- Modify: `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb`
- Modify: `app/domains/assistant/ai_agents/assistant/ai/router.rb`
- Modify: `spec/ai_agents/assistant/ai/router_spec.rb`

#### Steps

- [ ] **Step 1: Add `:overview` to `INTENTS`.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb`. Find:
  ```ruby
  INTENTS = %i[
    create_customer update_customer find_customer
    queue_customer  walk_in_session finish_session
    add_order       remove_order    issue_invoice
    out_of_scope
  ].freeze
  ```
  Replace with:
  ```ruby
  INTENTS = %i[
    create_customer update_customer find_customer
    queue_customer  walk_in_session finish_session
    add_order       remove_order    issue_invoice
    overview
    out_of_scope
  ].freeze
  ```

- [ ] **Step 2: Add an intent-semantics line to the system prompt.**

  In the same file, find the `SYSTEM_PROMPT` heredoc's "Intent semantics" block. Find the line:
  ```text
    - out_of_scope: delete records, export data, capture payment, refunds.
  ```
  Insert a new line *above* it:
  ```text
    - overview: a request for a daily operational summary or dashboard
      snapshot. Phrases like "how's today going", "show today's summary",
      "what's the queue", "daily overview", "what's happening today" all
      classify as overview.
  ```

- [ ] **Step 3: Add the Router branch.**

  Edit `app/domains/assistant/ai_agents/assistant/ai/router.rb`. In the `dispatch` method, find the `case classification[:intent]` block. It currently has `when :multi` and `when :out_of_scope` branches.

  Add a new branch above the `when :out_of_scope` line:
  ```ruby
        when :overview
          Broadcaster.assistant(@chat, Overview.report(@chat))
  ```

- [ ] **Step 4: Append the router integration spec.**

  Edit `spec/ai_agents/assistant/ai/router_spec.rb`. Before the final `end` of the outermost describe block, add:
  ```ruby
    describe "#route — overview" do
      before do
        allow(Assistant::AI::IntentClassifier).to receive(:classify)
          .and_return(intent: :overview)
        allow(Assistant::AI::Overview).to receive(:report).and_return("Today: nothing yet.")
      end

      it "broadcasts the Overview report" do
        expect(Assistant::AI::Broadcaster).to receive(:assistant)
          .with(chat, "Today: nothing yet.")
        described_class.new(chat).route("how's today going?")
      end

      it "preserves an in-flight active_agent (read-only)" do
        chat.update!(ai_session: {
          "active_agent" => "walk_in_session",
          "agent_state"  => { "state" => "confirming" }
        })

        allow(Assistant::AI::Broadcaster).to receive(:assistant)
        described_class.new(chat).route("how's today going?")

        expect(chat.reload.ai_session["active_agent"]).to eq("walk_in_session")
        expect(chat.reload.ai_session["agent_state"]).to include("state" => "confirming")
      end
    end
  ```

- [ ] **Step 5: Run the router spec.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai/router_spec.rb 2>&1 | tail -10
  ```
  Expected: existing router examples + 2 new = all green.

- [ ] **Step 6: Run the full v2 spec suite to confirm no regressions.**
  ```bash
  with-rvm bin/rspec spec/ai_agents/assistant/ai 2>&1 | tail -10
  ```
  Expected: full suite green (cumulative count from prior plans + 10 new from this plan).

- [ ] **Step 7: Stage (DO NOT COMMIT).**
  ```bash
  git add app/domains/assistant/ai_agents/assistant/ai/intent_classifier.rb \
          app/domains/assistant/ai_agents/assistant/ai/router.rb \
          spec/ai_agents/assistant/ai/router_spec.rb
  ```

#### Critical constraints

- **DO NOT run `git commit`.**
- **Use `with-rvm` for Ruby commands.**
- The `:overview` branch must be inserted ABOVE `:out_of_scope` so the case dispatch sees it as a specific match before the catch-all.

---

## Closing checklist

After all 3 tasks complete:

- [ ] `with-rvm bin/rspec spec/ai_agents/assistant/ai` is green (cumulative — Plans 1-4 + Phase 9 + this plan).
- [ ] `Router::TASK_MAP` is unchanged (still 9 entries).
- [ ] `IntentClassifier::INTENTS` has 11 entries (9 task + overview + out_of_scope).
- [ ] One new file: `app/domains/assistant/ai_agents/assistant/ai/overview.rb`.
- [ ] One new spec: `spec/ai_agents/assistant/ai/overview_spec.rb` with 8 examples.
- [ ] One new cassette: `spec/cassettes/assistant/ai/overview/narrate_busy_day.yml`.
- [ ] Two router spec examples added.

## What's NOT in this plan

Per the spec's "Out of scope for v1":
- Filtering by provider / customer / date range
- Composable sub-intents (`:waiting_list`, `:orders_today`)
- Per-customer wait-time alerts as separate notifications
- Email / push summary
- Report caching
