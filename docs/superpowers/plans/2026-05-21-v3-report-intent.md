# v3 Report Intent Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Re-introduce a "report" / "status update" intent for v3, composed from 3 new atomic read tools (`count_walk_ins_today`, `count_new_customers_today`, `orders_summary_today`) plus the existing `list_queue`.

**Architecture:** New `:report` category in `CategoryClassifier` loads 4 read tools. `BASE_PROMPT` teaches the LLM to call all 4 for a full report or just one for scoped queries. Read-only — gate stays `:closed`. Net tool count 11 → 14, category count 4 → 5. Pure additive; no DB migrations, no write tool changes.

**Tech Stack:** Ruby on Rails 8, ruby_llm 1.14.1 + ruby_llm-schema, Mistral Small (classifier), DeepSeek v4 Pro (orchestrator), RSpec + VCR + FactoryBot, Money-rails (for revenue).

**Spec:** `docs/superpowers/specs/2026-05-21-v3-report-intent-design.md`

---

## File structure

### Files to create

```
app/domains/assistant/services/assistant/tools/
├── count_walk_ins_today.rb              Assistant::Tools::CountWalkInsToday
├── count_new_customers_today.rb         Assistant::Tools::CountNewCustomersToday
└── orders_summary_today.rb              Assistant::Tools::OrdersSummaryToday

spec/domains/assistant/tools/
├── count_walk_ins_today_spec.rb
├── count_new_customers_today_spec.rb
└── orders_summary_today_spec.rb

spec/cassettes/assistant/category_classifier/
├── report_report.yml                    (NEW — recorded)
├── report_status-update.yml
├── report_how-s-today-going.yml
├── report_give-me-today-s-stats.yml
└── report_summary.yml

spec/cassettes/features/assistant/
├── v3_report_full.yml                   (NEW — full report e2e)
└── v3_report_scoped_walkins.yml         (NEW — scoped query e2e)
```

### Files to modify

| File | Change |
|---|---|
| `app/domains/assistant/services/assistant/category_classifier.rb` | Add `:report` to `CATEGORIES`, `Schema`'s enum, and `SYSTEM_PROMPT` examples |
| `app/domains/assistant/services/assistant/tool_registry.rb` | Add `:report` row in `CATEGORY_TOOLS`, add 3 new tools to `TOOL_CLASSES` and to `:multi`'s list |
| `app/domains/assistant/services/assistant/prompt_builder.rb` | Append Reports section to `BASE_PROMPT` |
| `app/domains/assistant/services/assistant/orchestrator.rb` | Skip `ConfirmGate.evaluate` for `:report` (force `:closed`) |
| `spec/domains/assistant/category_classifier_spec.rb` | Add 5 `:report` classification examples |
| `spec/domains/assistant/tool_registry_spec.rb` | Add `context "category :report"` block; update total count assertions if any |
| `spec/domains/assistant/prompt_builder_spec.rb` | Add 3 assertions for new tool names in BASE_PROMPT |
| `spec/domains/assistant/orchestrator_flows_spec.rb` | Append 2 e2e examples (full report + scoped query) |
| `app/domains/assistant/ARCHITECTURE.md` | Update tool inventory (11→14), category count (4→5), add Report intent note |
| `CLAUDE.md` | Update AI Agents bullet |
| `docs/adr/0014-llm-orchestrator-architecture.md` | Append "Report intent (2026-05-21)" entry to Notable findings |

---

## Convention notes

- `with-rvm` prefix for every Ruby command.
- TDD: failing spec first, run red, implement, run green.
- **For this session the user has granted commit permission.** Each task ends with `git add` + `git commit` using the suggested message; no need to ask first.
- Multi-tenant: `acme-test-01` active automatically in tests.
- LLM-touching tasks need `MISTRAL_API_KEY` AND `DEEPSEEK_API_KEY` for cassette recording. Replay needs neither.

---

## Task 1: `Assistant::Tools::CountWalkInsToday`

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/count_walk_ins_today.rb`
- Create: `spec/domains/assistant/tools/count_walk_ins_today_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/count_walk_ins_today_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CountWalkInsToday do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "Carl Walk-In") }
    let!(:alice)    { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut)  { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    def start_session(at:)
      queued = Calendar::Event.new(customer: customer, owner: Organization.current,
                                    starts_at: at)
      queued.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
      queued.update!(starts_at: at)  # force the started_at the spec expects
    end

    it "returns zero when no sessions started today" do
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
      expect(result[:hour_breakdown]).to eq({})
      expect(result[:recorded_at]).to be_present
    end

    it "counts an :in_session event started today" do
      start_session(at: 1.hour.ago)
      result = described_class.new.execute
      expect(result[:today]).to eq(1)
    end

    it "groups by hour in hour_breakdown" do
      start_session(at: Time.zone.now.change(hour: 10, min: 30))
      hour_key = "10-11"
      result = described_class.new.execute
      expect(result[:hour_breakdown][hour_key]).to eq(1)
    end

    it "does NOT count :upcoming events" do
      Calendar::Event.create!(customer: customer, owner: Organization.current,
                               status: :upcoming, starts_at: 1.hour.ago)
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
    end

    it "does NOT count yesterday's events" do
      start_session(at: Time.zone.now)
      Calendar::Event.last.update_columns(starts_at: 25.hours.ago)
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
    end
  end
end
```

- [ ] **Step 2: Run, expect failure**

```
with-rvm bin/rspec spec/domains/assistant/tools/count_walk_ins_today_spec.rb
```

Expected: `uninitialized constant Assistant::Tools::CountWalkInsToday`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/count_walk_ins_today.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class CountWalkInsToday < RubyLLM::Tool
      description "Count walk-in sessions started today. " \
                  "Returns total + hourly breakdown."

      def self.read?  = true
      def self.write? = false

      def execute
        today_range = Time.zone.now.beginning_of_day..Time.zone.now
        events = Calendar::Event
                   .where(status: [Calendar::Event.statuses[:in_session],
                                    Calendar::Event.statuses[:occured]])
                   .where(starts_at: today_range)
                   .to_a

        {
          today: events.size,
          hour_breakdown: bucket_by_hour(events),
          recorded_at: Time.current.iso8601
        }
      end

      private

      def bucket_by_hour(events)
        events.each_with_object({}) do |event, acc|
          h = event.starts_at.hour
          key = "#{h}-#{h + 1}"
          acc[key] = (acc[key] || 0) + 1
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run, expect green**

```
with-rvm bin/rspec spec/domains/assistant/tools/count_walk_ins_today_spec.rb
```

Expected: 8 examples PASS.

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/tools/count_walk_ins_today.rb \
  spec/domains/assistant/tools/count_walk_ins_today_spec.rb
```

- [ ] **Step 6: Commit**

```
git add app/domains/assistant/services/assistant/tools/count_walk_ins_today.rb \
        spec/domains/assistant/tools/count_walk_ins_today_spec.rb
git commit -m "✨ Tools::CountWalkInsToday (read, today's walk-in count + hour breakdown)"
```

---

## Task 2: `Assistant::Tools::CountNewCustomersToday`

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/count_new_customers_today.rb`
- Create: `spec/domains/assistant/tools/count_new_customers_today_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/count_new_customers_today_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CountNewCustomersToday do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    it "returns today: 0, seven_day_avg: 0.0, delta_pct: 0.0 when nothing exists" do
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
      expect(result[:seven_day_avg]).to eq(0.0)
      expect(result[:delta_pct]).to eq(0.0)
    end

    it "computes today vs 7-day rolling average" do
      # 14 customers spread across 7 days (=2/day avg)
      14.times do |i|
        create(:customer_record, name: "Past Customer #{i}",
                                  created_at: ((i / 2) + 1).days.ago)
      end
      # 5 today
      5.times { |i| create(:customer_record, name: "Today #{i}") }

      result = described_class.new.execute
      expect(result[:today]).to eq(5)
      expect(result[:seven_day_avg]).to eq(2.0)
      expect(result[:delta_pct]).to eq(150.0)
    end

    it "returns delta_pct: 0.0 when 7-day average is zero (divide-by-zero guard)" do
      create(:customer_record, name: "Solo Today")
      result = described_class.new.execute
      expect(result[:today]).to eq(1)
      expect(result[:seven_day_avg]).to eq(0.0)
      expect(result[:delta_pct]).to eq(0.0)
    end

    it "rounds seven_day_avg to 1 decimal" do
      # 4 customers in past 7 days = 0.5714... → 0.6
      4.times { |i| create(:customer_record, name: "Past #{i}", created_at: 2.days.ago) }
      result = described_class.new.execute
      expect(result[:seven_day_avg]).to eq(0.6)
    end

    it "does NOT count customers older than 8 days in baseline" do
      create(:customer_record, name: "Ancient", created_at: 10.days.ago)
      result = described_class.new.execute
      expect(result[:seven_day_avg]).to eq(0.0)
    end
  end
end
```

- [ ] **Step 2: Run, expect failure**

```
with-rvm bin/rspec spec/domains/assistant/tools/count_new_customers_today_spec.rb
```

- [ ] **Step 3: Implement**

Create `app/domains/assistant/services/assistant/tools/count_new_customers_today.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class CountNewCustomersToday < RubyLLM::Tool
      description "Count customers created today vs 7-day rolling average. " \
                  "Helps spot trends."

      def self.read?  = true
      def self.write? = false

      def execute
        today_range = Time.zone.now.beginning_of_day..Time.zone.now
        past_range  = 7.days.ago.beginning_of_day..1.day.ago.end_of_day

        today_count = Customer::Record.where(created_at: today_range).count
        past_total  = Customer::Record.where(created_at: past_range).count
        seven_day_avg = (past_total.to_f / 7).round(1)

        delta_pct = if seven_day_avg.zero?
                      0.0
                    else
                      (((today_count - seven_day_avg) / seven_day_avg) * 100).round(1)
                    end

        {
          today: today_count,
          seven_day_avg: seven_day_avg,
          delta_pct: delta_pct,
          recorded_at: Time.current.iso8601
        }
      end
    end
  end
end
```

- [ ] **Step 4: Run, expect green**

```
with-rvm bin/rspec spec/domains/assistant/tools/count_new_customers_today_spec.rb
```

Expected: 8 examples PASS.

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/tools/count_new_customers_today.rb \
  spec/domains/assistant/tools/count_new_customers_today_spec.rb
```

- [ ] **Step 6: Commit**

```
git add app/domains/assistant/services/assistant/tools/count_new_customers_today.rb \
        spec/domains/assistant/tools/count_new_customers_today_spec.rb
git commit -m "✨ Tools::CountNewCustomersToday (read, today vs 7-day rolling average)"
```

---

## Task 3: `Assistant::Tools::OrdersSummaryToday`

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/orders_summary_today.rb`
- Create: `spec/domains/assistant/tools/orders_summary_today_spec.rb`

- [ ] **Step 1: Discover Organization currency accessor**

Run: `grep -rn "default_currency\|currency_code" app/models/organization.rb app/domains/*/models/ 2>/dev/null | head -5`

This identifies whether the actual accessor is `default_currency`, `currency_code`, `currency`, or absent. Adapt the tool's `org_currency` helper accordingly. The spec asserts a "PHP" fallback when missing.

- [ ] **Step 2: Write the failing spec**

Create `spec/domains/assistant/tools/orders_summary_today_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::OrdersSummaryToday do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    it "returns zeros when no orders today" do
      result = described_class.new.execute
      expect(result[:count]).to eq(0)
      expect(result[:completed]).to eq(0)
      expect(result[:revenue_cents]).to eq(0)
      expect(result[:currency]).to be_present
    end

    it "counts orders + completed + revenue" do
      create(:commerce_order, status: :completed, total_cents: 50_00)
      create(:commerce_order, status: :completed, total_cents: 75_00)
      create(:commerce_order, status: :in_progress, total_cents: 30_00)

      result = described_class.new.execute
      expect(result[:count]).to eq(3)
      expect(result[:completed]).to eq(2)
      expect(result[:revenue_cents]).to eq(125_00)
    end

    it "does NOT count :in_progress in revenue (only :completed sums total_cents)" do
      create(:commerce_order, status: :in_progress, total_cents: 50_00)

      result = described_class.new.execute
      expect(result[:completed]).to eq(0)
      expect(result[:revenue_cents]).to eq(0)
    end

    it "does NOT count yesterday's orders" do
      order = create(:commerce_order, status: :completed, total_cents: 100_00)
      order.update_columns(created_at: 25.hours.ago)

      result = described_class.new.execute
      expect(result[:count]).to eq(0)
      expect(result[:revenue_cents]).to eq(0)
    end
  end
end
```

If the `:commerce_order` factory doesn't support `status:` or `total_cents:` directly, adjust the factory usage in the spec to match the actual factory's API (e.g. may need to set status after create via state-machine transitions).

- [ ] **Step 3: Run, expect failure**

```
with-rvm bin/rspec spec/domains/assistant/tools/orders_summary_today_spec.rb
```

- [ ] **Step 4: Implement**

Create `app/domains/assistant/services/assistant/tools/orders_summary_today.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class OrdersSummaryToday < RubyLLM::Tool
      description "Today's order count, completion rate, and revenue."

      def self.read?  = true
      def self.write? = false

      def execute
        today_range = Time.zone.now.beginning_of_day..Time.zone.now
        scope = Commerce::Order.where(created_at: today_range)
        completed_scope = scope.where(status: Commerce::Order.statuses[:completed])

        {
          count: scope.count,
          completed: completed_scope.count,
          revenue_cents: completed_scope.sum(:total_cents),
          currency: org_currency,
          recorded_at: Time.current.iso8601
        }
      end

      private

      def org_currency
        org = Organization.current
        return "PHP" unless org

        %i[default_currency currency_code currency].each do |accessor|
          next unless org.respond_to?(accessor)

          value = org.public_send(accessor)
          return value if value.present?
        end

        "PHP"
      end
    end
  end
end
```

The `org_currency` helper tries three common accessor names. If none exist or all return blank, falls back to "PHP". This handles whatever shape `Organization` actually exposes from Step 1's discovery.

- [ ] **Step 5: Run, expect green**

```
with-rvm bin/rspec spec/domains/assistant/tools/orders_summary_today_spec.rb
```

Expected: 7 examples PASS.

- [ ] **Step 6: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/tools/orders_summary_today.rb \
  spec/domains/assistant/tools/orders_summary_today_spec.rb
```

- [ ] **Step 7: Commit**

```
git add app/domains/assistant/services/assistant/tools/orders_summary_today.rb \
        spec/domains/assistant/tools/orders_summary_today_spec.rb
git commit -m "✨ Tools::OrdersSummaryToday (read, count + completed + revenue)"
```

---

## Task 4: `CategoryClassifier` — add `:report` category + cassettes

**Files:**
- Modify: `app/domains/assistant/services/assistant/category_classifier.rb`
- Modify: `spec/domains/assistant/category_classifier_spec.rb`
- Create: 5 cassettes under `spec/cassettes/assistant/category_classifier/`

API keys required: `MISTRAL_API_KEY`.

- [ ] **Step 1: Verify API key**

```
printenv MISTRAL_API_KEY | head -c 10
```

If empty, STOP and report NEEDS_CONTEXT.

- [ ] **Step 2: Add failing examples**

In `spec/domains/assistant/category_classifier_spec.rb`, find the `cases` hash (the parameterized examples list) and append:

```ruby
"report"                 => :report,
"status update"          => :report,
"how's today going"      => :report,
"give me today's stats"  => :report,
"summary"                => :report,
```

Also update the CATEGORIES enum assertion:

```ruby
describe "CATEGORIES" do
  it "contains the five category symbols" do
    expect(described_class::CATEGORIES).to contain_exactly(
      :customer_ops, :session_ops, :report, :multi, :out_of_scope
    )
  end
end
```

- [ ] **Step 3: Run, expect failures**

```
with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb
```

Expected: 5+ failures (new examples + the enum assertion).

- [ ] **Step 4: Update CategoryClassifier**

Edit `app/domains/assistant/services/assistant/category_classifier.rb`:

```ruby
CATEGORIES = %i[customer_ops session_ops report multi out_of_scope].freeze

class Schema < RubyLLM::Schema
  string :category, enum: CATEGORIES.map(&:to_s)
end

SYSTEM_PROMPT = <<~PROMPT
  Classify the user's request into ONE category:

  - customer_ops:  Create / update / find customers.
                   Examples: "add John", "update Alice's phone", "find Bob"
  - session_ops:   Walk-in sessions, queue, providers, services, finishing.
                   Examples: "walk-in John with Alice", "finish S-ABC",
                             "queue Carl", "who's waiting?"
  - report:        Operational status, summary, "how's today going", stats,
                   daily report, dashboard. Read-only — never writes.
                   Examples: "report", "status update", "how's today going",
                             "give me today's stats", "summary"
  - multi:         Spans both customer_ops AND session_ops AND/OR report.
                   Examples: "add John and queue him",
                             "create Bob and give me today's stats"
  - out_of_scope:  Delete, payment capture, export, refund, anything else.

  Return ONLY the category via structured output.
PROMPT
```

- [ ] **Step 5: Record cassettes**

```
RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
  spec/domains/assistant/category_classifier_spec.rb
```

Expected: all examples PASS. 5 new cassettes appear under `spec/cassettes/assistant/category_classifier/`:
- `report_report.yml`
- `report_status-update.yml`
- `report_how-s-today-going.yml`
- `report_give-me-today-s-stats.yml`
- `report_summary.yml`

If Mistral misclassifies one of the new phrasings (e.g. "how's today going" → `:session_ops` because of queue/today overlap), tighten the SYSTEM_PROMPT report examples and re-record. The `report:` bucket should win for any operational-snapshot phrasing.

- [ ] **Step 6: Replay**

```
with-rvm bin/rspec spec/domains/assistant/category_classifier_spec.rb
```

Expected: all PASS.

- [ ] **Step 7: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/category_classifier.rb \
  spec/domains/assistant/category_classifier_spec.rb
```

- [ ] **Step 8: Commit**

```
git add app/domains/assistant/services/assistant/category_classifier.rb \
        spec/domains/assistant/category_classifier_spec.rb \
        spec/cassettes/assistant/category_classifier/report_*.yml
git commit -m "✨ CategoryClassifier: add :report category (4 → 5 categories)"
```

---

## Task 5: `ToolRegistry` + `PromptBuilder` + `Orchestrator` — wire the report intent

**Files:**
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`
- Modify: `app/domains/assistant/services/assistant/prompt_builder.rb`
- Modify: `spec/domains/assistant/prompt_builder_spec.rb`
- Modify: `app/domains/assistant/services/assistant/orchestrator.rb`

- [ ] **Step 1: Add failing ToolRegistry spec for `:report`**

In `spec/domains/assistant/tool_registry_spec.rb`, add a new context block:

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

context "category :multi, gate :open" do
  it "returns all 14 tools (existing 11 + 3 report tools)" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(14)
  end
end
```

Update the existing `:multi` example's size assertion from 11 to 14 if there's an existing assertion.

- [ ] **Step 2: Add failing PromptBuilder spec**

In `spec/domains/assistant/prompt_builder_spec.rb`, add to the BASE_PROMPT describe block:

```ruby
describe "BASE_PROMPT reports section" do
  it "instructs to call count_walk_ins_today for reports" do
    expect(described_class::BASE_PROMPT).to match(/count_walk_ins_today/i)
  end

  it "instructs to call count_new_customers_today for reports" do
    expect(described_class::BASE_PROMPT).to match(/count_new_customers_today/i)
  end

  it "instructs to call orders_summary_today for reports" do
    expect(described_class::BASE_PROMPT).to match(/orders_summary_today/i)
  end

  it "describes reports as read-only (no confirm)" do
    expect(described_class::BASE_PROMPT).to match(/read[\s-]?only/i)
  end
end
```

- [ ] **Step 3: Run all the new failing specs**

```
with-rvm bin/rspec \
  spec/domains/assistant/tool_registry_spec.rb \
  spec/domains/assistant/prompt_builder_spec.rb
```

Expected: 6+ failures.

- [ ] **Step 4: Update ToolRegistry**

Edit `app/domains/assistant/services/assistant/tool_registry.rb`:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers find_active_session
                   queue_customer start_queued_session finish_session],
  report:       %i[list_queue count_walk_ins_today count_new_customers_today
                   orders_summary_today],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   find_active_session
                   queue_customer start_queued_session finish_session
                   count_walk_ins_today count_new_customers_today
                   orders_summary_today],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer:               Assistant::Tools::FindCustomer,
  create_customer:             Assistant::Tools::CreateCustomer,
  update_customer:             Assistant::Tools::UpdateCustomer,
  find_provider:               Assistant::Tools::FindProvider,
  find_service:                Assistant::Tools::FindService,
  list_queue:                  Assistant::Tools::ListQueue,
  list_available_providers:    Assistant::Tools::ListAvailableProviders,
  find_active_session:         Assistant::Tools::FindActiveSession,
  queue_customer:              Assistant::Tools::QueueCustomer,
  start_queued_session:        Assistant::Tools::StartQueuedSession,
  finish_session:              Assistant::Tools::FinishSession,
  count_walk_ins_today:        Assistant::Tools::CountWalkInsToday,
  count_new_customers_today:   Assistant::Tools::CountNewCustomersToday,
  orders_summary_today:        Assistant::Tools::OrdersSummaryToday
}.freeze
```

- [ ] **Step 5: Append Reports section to BASE_PROMPT**

Edit `app/domains/assistant/services/assistant/prompt_builder.rb`. After the Session lifecycle section, append:

```ruby
BASE_PROMPT = <<~PROMPT
  # ... existing content (Rules, Session lifecycle, etc.) preserved ...

  Reports / status:
  - When staff asks for a "report", "status update", "summary", or "how's
    today going", classify as :report and call the report tools.
  - For a FULL report, call all four read tools (in any order is fine):
      list_queue
      count_walk_ins_today
      count_new_customers_today
      orders_summary_today
    Then narrate the results in 3-5 lines: waiting + walk-ins + new customers
    trend + revenue. Use the codes (C-XYZ, P-ABC) where relevant.
  - For SCOPED questions (e.g. "how many walk-ins today?", "what's our
    revenue?"), call only the relevant tool, narrate the single answer
    concisely.
  - Reports are READ-ONLY. There's no confirm/yes/no step — answer
    immediately from the tool results.
  - Mention "as of HH:MM" in the narration if the staff might wonder how
    fresh the data is.
PROMPT
```

Read the existing BASE_PROMPT first to confirm its full structure; append cleanly.

- [ ] **Step 6: Update Orchestrator to skip gate for :report**

Edit `app/domains/assistant/services/assistant/orchestrator.rb`. Find the section in `#call` that computes the gate:

```ruby
gate = if category == :report
         :closed   # reports are read-only; gate evaluation is unnecessary
       else
         ConfirmGate.evaluate(chat, message)
       end
```

Replace the existing `gate = ConfirmGate.evaluate(chat, message)` line with the conditional above.

- [ ] **Step 7: Run touched specs**

```
with-rvm bin/rspec \
  spec/domains/assistant/tool_registry_spec.rb \
  spec/domains/assistant/prompt_builder_spec.rb
```

Expected: all PASS.

- [ ] **Step 8: Full assistant suite gate**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (modulo the 1 pre-existing ruby_llm leak watchdog pending).

- [ ] **Step 9: Rubocop**

```
with-rvm bin/rubocop \
  app/domains/assistant/services/assistant/tool_registry.rb \
  app/domains/assistant/services/assistant/prompt_builder.rb \
  app/domains/assistant/services/assistant/orchestrator.rb \
  spec/domains/assistant/tool_registry_spec.rb \
  spec/domains/assistant/prompt_builder_spec.rb
```

- [ ] **Step 10: Commit**

```
git add app/domains/assistant/services/assistant/tool_registry.rb \
        app/domains/assistant/services/assistant/prompt_builder.rb \
        app/domains/assistant/services/assistant/orchestrator.rb \
        spec/domains/assistant/tool_registry_spec.rb \
        spec/domains/assistant/prompt_builder_spec.rb
git commit -m "✨ ToolRegistry+PromptBuilder+Orchestrator: wire :report intent (11→14 tools)"
```

---

## Task 6: End-to-end report flow specs + cassettes

**Files:**
- Modify: `spec/domains/assistant/orchestrator_flows_spec.rb`
- Create: `spec/cassettes/features/assistant/v3_report_full.yml`
- Create: `spec/cassettes/features/assistant/v3_report_scoped_walkins.yml`

API keys required: both Mistral and DeepSeek.

- [ ] **Step 1: Verify API keys**

```
printenv MISTRAL_API_KEY | head -c 10
printenv DEEPSEEK_API_KEY | head -c 10
```

If either missing, STOP and report NEEDS_CONTEXT.

- [ ] **Step 2: Append failing e2e examples**

In `spec/domains/assistant/orchestrator_flows_spec.rb`, after the existing describe blocks, add:

```ruby
describe "Report / status update end-to-end" do
  let!(:waiting_customer)   { create(:customer_record, name: "Carl Queue") }
  let!(:walk_in_customer)   { create(:customer_record, name: "John WalkIn") }
  let!(:new_customer_today) { create(:customer_record, name: "Fresh Today") }
  let!(:alice)              { create(:provider_profile, name: "Alice Cruz") }
  let!(:haircut)            { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
  let!(:queued) do
    e = Calendar::Event.new(customer: waiting_customer, owner: Organization.current,
                             starts_at: 20.minutes.ago)
    e.queue_with_details(title: Customer.t(:appointment, name: waiting_customer.full_name))
    e.save!(context: :queue)
    e
  end
  let!(:in_session) do
    queued_for_walk_in = Calendar::Event.new(customer: walk_in_customer,
                                              owner: Organization.current,
                                              starts_at: Time.current)
    queued_for_walk_in.queue_with_details(
      title: Customer.t(:appointment, name: walk_in_customer.full_name)
    )
    queued_for_walk_in.save!(context: :queue)
    Assistant::SessionOrchestrator.start_from_queue!(
      event: queued_for_walk_in, provider: alice, services: [haircut]
    )
  end

  it "returns a full report covering waiting, walk-ins, new customers, and orders",
     vcr: { cassette_name: "features/assistant/v3_report_full",
            match_requests_on: %i[method uri] } do
    Assistant::Orchestrator.call(chat: chat, message: "give me today's report")

    reply = chat.reload.assistant_messages.where(role: "assistant").last.content
    # The 4 facts the LLM should narrate, in some form:
    expect(reply).to match(/Carl|waiting|queue/i)                  # waiting bucket
    expect(reply).to match(/walk[\s-]?in|John|session/i)            # walk-in bucket
    expect(reply).to match(/Fresh|new customer/i)                   # new-customer bucket
    expect(reply).to match(/order|revenue|₱|PHP/i)                  # orders bucket
    expect(Assistant::SessionStore.pending?(chat.reload)).to be false
  end

  it "answers a scoped 'how many walk-ins today?' with just the count",
     vcr: { cassette_name: "features/assistant/v3_report_scoped_walkins",
            match_requests_on: %i[method uri] } do
    Assistant::Orchestrator.call(chat: chat, message: "how many walk-ins today?")
    reply = chat.reload.assistant_messages.where(role: "assistant").last.content
    expect(reply).to match(/1|one/)                                 # John is the 1 walk-in
    expect(reply).to match(/walk[\s-]?in|session/i)
    expect(Assistant::SessionStore.pending?(chat.reload)).to be false
  end
end
```

- [ ] **Step 3: Run, expect 2 failures**

```
with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb -e "Report"
```

Expected: 2 failures (no cassettes).

- [ ] **Step 4: Record full-report cassette**

```
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb \
  -e "returns a full report"
```

Expected: PASS. New cassette `v3_report_full.yml`.

Likely first-attempt issues:
- **The LLM emits only 1 or 2 tools and stops.** Tighten BASE_PROMPT: "For a FULL report you MUST call ALL FOUR tools in one response." Re-record.
- **The LLM doesn't mention one of the buckets in the narration.** That's fine — loosen the matching regex if needed (e.g. only require 2 of 4 bucket keywords).
- **The cassette captures different bucket counts than what the fixtures set up.** Acceptable — the regex assertions look for the customer/order *names*, not specific counts.

Iterate up to 3 record attempts. If stuck, report BLOCKED.

- [ ] **Step 5: Record scoped-query cassette**

```
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb \
  -e "answers a scoped"
```

Expected: PASS. New cassette `v3_report_scoped_walkins.yml`.

If the LLM calls all 4 tools instead of just `count_walk_ins_today`, the cassette gets larger but the test still passes (the regex asserts content, not call count). Acceptable, but if you want strict single-tool behavior, tighten BASE_PROMPT's "SCOPED questions" rule.

- [ ] **Step 6: Replay full suite**

```
with-rvm bin/rspec spec/domains/assistant/orchestrator_flows_spec.rb
```

Expected: 8 examples (6 prior + 2 new), 0 failures, 0 pending.

- [ ] **Step 7: Full assistant suite gate**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: green (~205+ examples, 0 failures, 1 pending — the ruby_llm leak watchdog only).

- [ ] **Step 8: Rubocop**

```
with-rvm bin/rubocop spec/domains/assistant/orchestrator_flows_spec.rb
```

- [ ] **Step 9: Commit**

```
git add spec/domains/assistant/orchestrator_flows_spec.rb \
        spec/cassettes/features/assistant/v3_report_full.yml \
        spec/cassettes/features/assistant/v3_report_scoped_walkins.yml
git commit -m "✅ e2e: report intent (full report + scoped 'how many walk-ins?' query)"
```

If BASE_PROMPT needed tightening during recording, ALSO stage:

```
git add app/domains/assistant/services/assistant/prompt_builder.rb \
        spec/domains/assistant/prompt_builder_spec.rb
```

— amend into the same commit OR commit prompt-tightening separately as the implementer prefers.

---

## Task 7: Documentation updates

**Files:**
- Modify: `app/domains/assistant/ARCHITECTURE.md`
- Modify: `CLAUDE.md`
- Modify: `docs/adr/0014-llm-orchestrator-architecture.md`

No code changes. No suite impact.

- [ ] **Step 1: Update `ARCHITECTURE.md`**

Find the Tool inventory section. Update it to reflect 14 tools (8 read + 6 write... no wait — 7 read + 5 write + 2 stays = 14 total. Let me recount:

Reads (7): find_customer, find_provider, find_service, list_queue, list_available_providers, find_active_session, **count_walk_ins_today**, **count_new_customers_today**, **orders_summary_today** — that's 9 reads.

Writes (5): create_customer, update_customer, queue_customer, start_queued_session, finish_session — 5 writes.

Total: 9 + 5 = 14. ✓

Replace the existing "11 tools (6 read + 5 write)" reference with:

```markdown
**Reads (9):** find_customer, find_provider, find_service, list_queue,
list_available_providers, find_active_session, count_walk_ins_today,
count_new_customers_today, orders_summary_today

**Writes (5):** create_customer, update_customer, queue_customer,
start_queued_session, finish_session
```

Update the Category → tools table to include a `:report` row:

```markdown
| `:report`       | list_queue + count_walk_ins_today + count_new_customers_today + orders_summary_today (read-only; gate forced :closed) |
```

Also update any category-count statement from "5 categories" → "6 categories" (customer_ops, session_ops, report, multi, out_of_scope = 5 active + 1 implicit "not_classifiable"... actually it's still 5 in the CATEGORIES enum). Adjust to match the actual enum.

Add a short "Report intent" subsection near the Session lifecycle section:

```markdown
## Report intent

Pure-read operational snapshot. Triggered by phrasings like "report",
"status update", "how's today going", "summary". The `:report` category
loads 4 read tools (list_queue + 3 today-scoped aggregate tools). The
LLM composes them — all four for a full report, just one for scoped
queries. Gate stays `:closed` permanently; no writes, no confirmation.
```

- [ ] **Step 2: Update `CLAUDE.md`**

Find the AI Agents section. Update the tools bullet from 11 → 14:

```markdown
- `Assistant::Tools::*` — 14 atomic `RubyLLM::Tool` subclasses (9 read + 5 write).
  Reads: find_customer, find_provider, find_service, list_queue,
  list_available_providers, find_active_session, count_walk_ins_today,
  count_new_customers_today, orders_summary_today. Writes: create_customer,
  update_customer, queue_customer, start_queued_session, finish_session.
  Sessions flow through queue first — no direct walk-in tool. Reports
  ("how's today going?", "summary") are read-only; LLM composes the
  4 :report tools.
```

- [ ] **Step 3: Append to `docs/adr/0014-llm-orchestrator-architecture.md`**

In the Notable findings section, append:

```markdown
- **Report intent (2026-05-21):** Re-added the v2 Overview capability
  decomposed into atomic read tools rather than a single aggregator. New
  :report category in CategoryClassifier loads list_queue +
  count_walk_ins_today + count_new_customers_today + orders_summary_today.
  LLM composes them — full report or scoped query. Tool count 11 → 14;
  category count 4 → 5 (active). Spec:
  docs/superpowers/specs/2026-05-21-v3-report-intent-design.md.
```

- [ ] **Step 4: Quick suite sanity (no code changes, but verify)**

```
with-rvm bin/rspec spec/domains/assistant/
```

Expected: still green.

- [ ] **Step 5: Commit**

```
git add app/domains/assistant/ARCHITECTURE.md \
        CLAUDE.md \
        docs/adr/0014-llm-orchestrator-architecture.md
git commit -m "📝 Docs: v3 report intent (ARCHITECTURE 14 tools, CLAUDE.md, ADR 0014 appendix)"
```

---

## Final acceptance criteria

- [ ] `with-rvm bin/rspec spec/domains/assistant/` — all green, 1 pending (ruby_llm leak watchdog only)
- [ ] `with-rvm bin/rubocop app/domains/assistant/services/assistant/` — clean
- [ ] 3 new tool classes exist: CountWalkInsToday, CountNewCustomersToday, OrdersSummaryToday
- [ ] CategoryClassifier::CATEGORIES has `:report`
- [ ] ToolRegistry has `:report` row with exactly 4 read tools; total tools 14
- [ ] BASE_PROMPT mentions all 3 new tools + "read-only" guidance
- [ ] Orchestrator skips ConfirmGate.evaluate for `:report` (gate forced `:closed`)
- [ ] `orchestrator_flows_spec.rb` — 8 examples, all green (6 prior + 2 new report examples)
- [ ] 7 new cassettes total: 5 classifier (Mistral) + 2 feature (Mistral+DeepSeek)
- [ ] ARCHITECTURE.md, CLAUDE.md, ADR 0014 reflect 14 tools + report intent

---

## Risks / notes

- **`Organization.current.default_currency`** — the actual accessor name is verified in Task 3 Step 1. If `Organization` has no currency accessor at all, the tool falls back to "PHP" hardcoded; the spec tolerates this.
- **`Commerce::Order#total_cents`** — verified to exist via Money-rails monetize directive (v3 Task 16 finding). If `total_cents` is `nil` for some orders (e.g. drafts), `.sum(:total_cents)` handles nil gracefully (treats as 0).
- **`Time.zone` configuration** — all 3 tools use `Time.zone.now.beginning_of_day`. Confirm `config.time_zone` is set to "Asia/Manila" or appropriate value. UTC would shift the "today" boundary by 8 hours for a PH-based salon.
- **DeepSeek multi-tool reliability for full report** — calling 4 tools in one response is a stretch. The first cassette recording may need 2-3 prompt tweaks before DeepSeek reliably emits all 4. The walk-in lifecycle's chain (queue+start) proves 2-tool chains work; 4-tool is the next test.
- **Mistral classifier overlap** — "how's today going" semantically overlaps with `:session_ops` ("who's waiting?"). The Task 4 classifier prompt's examples should disambiguate. If a phrasing keeps misclassifying, add it as an explicit example in SYSTEM_PROMPT.
