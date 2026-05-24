# Walk-in Availability Rule Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Walk-in sessions only start when a provider is immediately available; otherwise the assistant presents numbered queue options and acts on the staff's digit pick.

**Architecture:** Five-file change on top of v3. Extend `ConfirmGate` to recognise bare-digit option picks; extend `QueueCustomer` with optional `provider_id`; add a new read tool `ListAvailableProviders`; teach `BASE_PROMPT` the walk-in branching logic; add orchestrator + feature specs covering the busy-provider fallback. No new domain model, no schema migrations.

**Tech Stack:** Ruby on Rails 8, ruby_llm 1.14.1 + ruby_llm-schema, Mistral Small (classifier), DeepSeek v4 Pro (orchestrator), VectorEmbedding+hybrid_search, RSpec + VCR + FactoryBot.

**Spec:** `docs/superpowers/specs/2026-05-21-walk-in-availability-rule-design.md`

---

## File structure

### Files to create

```
app/domains/assistant/services/assistant/tools/
└── list_available_providers.rb         Assistant::Tools::ListAvailableProviders

spec/domains/assistant/tools/
└── list_available_providers_spec.rb

spec/cassettes/assistant/orchestrator/
└── walk_in_busy_provider_pick_queue_for_provider.yml

spec/cassettes/features/assistant/
└── v3_walk_in_busy.yml
```

### Files to modify

| File | Change |
|---|---|
| `app/domains/assistant/services/assistant/confirm_gate.rb` | `OPTION_PICK` + `OPTION_REQUEST` regex, `option_pick?`/`option_pick` methods, extend `evaluate` + `confirmation_request?` |
| `app/domains/assistant/services/assistant/tools/queue_customer.rb` | optional `provider_id` param + per-provider dedup + `owner` selection |
| `app/domains/assistant/services/assistant/tool_registry.rb` | register `ListAvailableProviders` in `:session_ops`, `:multi`, and `TOOL_CLASSES` |
| `app/domains/assistant/services/assistant/prompt_builder.rb` | append walk-in branching guidance to `BASE_PROMPT` |
| `spec/domains/assistant/confirm_gate_spec.rb` | add ~8 examples covering digit picks + enumerated-options recognition |
| `spec/domains/assistant/tools/queue_customer_spec.rb` | add ~3 examples for the `provider_id` path |
| `spec/domains/assistant/tool_registry_spec.rb` | update existing examples — counts go up by 1 (sessions reads), 1 (sessions writes-open), 1 (multi) |
| `spec/domains/assistant/prompt_builder_spec.rb` | add 2 examples asserting the walk-in guidance is in `BASE_PROMPT` |
| `spec/domains/assistant/orchestrator_spec.rb` | add a `walk-in with busy provider` context (1 example, 1 cassette) |
| `spec/features/assistant/v3_orchestrator_flows_spec.rb` | add `v3 walk-in (busy)` example (1 example, 1 cassette) |

---

## Convention notes

- `with-rvm` prefix for every Ruby command.
- TDD: write failing spec first, run it red, implement, run it green, commit.
- Each task ends with a `git add` + suggested commit message. The user runs the actual commit.
- Multi-tenancy: specs run in `acme-test-01` automatically.
- Cassettes: tag specs `:mistral`, `:deepseek`. Re-record via `RERECORD_CASSETTES=1 with-rvm bin/rspec --tag <tag> <path>`.

---

## Task 1: Extend `Assistant::ConfirmGate` for digit picks

**Files:**
- Modify: `app/domains/assistant/services/assistant/confirm_gate.rb`
- Modify: `spec/domains/assistant/confirm_gate_spec.rb`

- [ ] **Step 1: Add the failing examples first**

Open `spec/domains/assistant/confirm_gate_spec.rb` and add these blocks before the closing `end`:

```ruby
describe ".option_pick?" do
  it("matches '1'")    { expect(described_class.option_pick?("1")).to be true }
  it("matches '(2)'")  { expect(described_class.option_pick?("(2)")).to be true }
  it("matches '3.'")   { expect(described_class.option_pick?("3.")).to be true }
  it("does NOT match '1 queue alice'") { expect(described_class.option_pick?("1 queue alice")).to be false }
  it("does NOT match '0'") { expect(described_class.option_pick?("0")).to be false }
  it("does NOT match '12'") { expect(described_class.option_pick?("12")).to be false }
end

describe ".option_pick" do
  it("returns the integer") { expect(described_class.option_pick("(2)")).to eq(2) }
  it("returns nil on miss") { expect(described_class.option_pick("yes")).to be_nil }
end

describe ".confirmation_request? with enumerated options" do
  it "matches '(1) Queue Alice (2) Queue any (3) Cancel'" do
    expect(described_class.confirmation_request?("(1) Queue Alice (2) Queue any (3) Cancel")).to be true
  end
end

describe ".evaluate with option pick" do
  let(:chat_with_pending) do
    build_stubbed(:assistant_chat,
                  ai_session: { "pending_action" => { "summary" => "options...", "category" => "session_ops" } })
  end
  let(:chat_idle) { build_stubbed(:assistant_chat, ai_session: {}) }

  it "opens gate when message is a digit and pending exists" do
    expect(described_class.evaluate(chat_with_pending, "1")).to eq(:open)
  end

  it "stays closed when digit but no pending" do
    expect(described_class.evaluate(chat_idle, "1")).to eq(:closed)
  end
end
```

- [ ] **Step 2: Run the spec to see them fail**

```
with-rvm bin/rspec spec/domains/assistant/confirm_gate_spec.rb
```
Expected: 8+ new failures with `NoMethodError` (no `option_pick?` etc.) or wrong evaluate result.

- [ ] **Step 3: Add constants + methods**

In `app/domains/assistant/services/assistant/confirm_gate.rb`, add to the module:

```ruby
OPTION_PICK    = /\A\s*\(?([1-9])\)?\s*[.!]?\s*\z/.freeze
OPTION_REQUEST = /^\s*\(\d+\)\s+\S/.freeze
```

Add the two new methods:

```ruby
def self.option_pick?(message)
  OPTION_PICK.match?(message.to_s)
end

def self.option_pick(message)
  m = OPTION_PICK.match(message.to_s)
  m && m[1].to_i
end
```

Extend `confirmation_request?`:

```ruby
def self.confirmation_request?(text)
  CONFIRM_REQUEST.match?(text.to_s) || OPTION_REQUEST.match?(text.to_s)
end
```

Extend `evaluate`:

```ruby
def self.evaluate(chat, user_message)
  return :closed unless chat.ai_session.is_a?(Hash) && chat.ai_session["pending_action"].present?
  return :open if affirmative?(user_message) || option_pick?(user_message)

  :closed
end
```

- [ ] **Step 4: Run the spec to see green**

```
with-rvm bin/rspec spec/domains/assistant/confirm_gate_spec.rb
```
Expected: all examples PASS (previously 21, new ~30).

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop app/domains/assistant/services/assistant/confirm_gate.rb spec/domains/assistant/confirm_gate_spec.rb
```

- [ ] **Step 6: Stage**

```
git add app/domains/assistant/services/assistant/confirm_gate.rb spec/domains/assistant/confirm_gate_spec.rb
```

Suggested commit: `✨ ConfirmGate: accept bare-digit option picks`

---

## Task 2: `Assistant::Tools::ListAvailableProviders`

**Files:**
- Create: `app/domains/assistant/services/assistant/tools/list_available_providers.rb`
- Create: `spec/domains/assistant/tools/list_available_providers_spec.rb`

- [ ] **Step 1: Discovery — verify polymorphic discriminator + factory**

```
grep -rn "owner_type" db/schema.rb app/domains/calendar/ | head -10
find spec/factories -path '*provider*' | head -3
```

Confirm: `calendar_events.owner_type` exists and Provider::Profile is stored as `"Provider::Profile"` (or whatever STI shortname). Also confirm the `:provider_profile` factory takes `name:`.

- [ ] **Step 2: Write the failing spec**

Create `spec/domains/assistant/tools/list_available_providers_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::ListAvailableProviders do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob)   { create(:provider_profile, name: "Bob Tan") }
    let!(:carl)  { create(:customer_record, name: "Carl Walk-In") }

    it "returns all providers when none are in-session" do
      result = described_class.new.execute
      names  = result[:providers].map { |p| p[:full_name] }
      expect(names).to contain_exactly("Alice Cruz", "Bob Tan")
    end

    it "excludes a provider who has a status_in_session event" do
      Calendar::Event.enqueue_and_start!(customer: carl, provider: alice,
                                          title: Customer.t(:appointment, name: carl.full_name))

      result = described_class.new.execute
      names  = result[:providers].map { |p| p[:full_name] }
      expect(names).to eq(["Bob Tan"])
    end

    it "returns no_providers_available when all providers are in session" do
      other_customer = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(customer: carl, provider: alice,
                                          title: Customer.t(:appointment, name: carl.full_name))
      Calendar::Event.enqueue_and_start!(customer: other_customer, provider: bob,
                                          title: Customer.t(:appointment, name: other_customer.full_name))

      result = described_class.new.execute
      expect(result).to include(error: "no_providers_available")
    end

    it "returns id, code, full_name for each provider" do
      result = described_class.new.execute
      first  = result[:providers].first
      expect(first.keys).to contain_exactly(:id, :code, :full_name)
    end
  end
end
```

- [ ] **Step 3: Run it red**

```
with-rvm bin/rspec spec/domains/assistant/tools/list_available_providers_spec.rb
```
Expected: FAIL with `uninitialized constant Assistant::Tools::ListAvailableProviders`.

- [ ] **Step 4: Implement the tool**

Create `app/domains/assistant/services/assistant/tools/list_available_providers.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class ListAvailableProviders < RubyLLM::Tool
      description "List providers who are currently available (not in a session). " \
                  "Returns up to 5. Use when no provider is named in a walk-in request."

      def self.read?  = true
      def self.write? = false

      def execute
        busy_ids = Calendar::Event.status_in_session
                                  .where(owner_type: "Provider::Profile")
                                  .pluck(:owner_id)
        records  = Provider::Profile.where.not(id: busy_ids).order(:id).limit(5)

        return { error: "no_providers_available" } if records.empty?

        { providers: records.map { |p| { id: p.id, code: p.code, full_name: p.full_name } } }
      end
    end
  end
end
```

If `Provider::Profile` STI / column name differs from the assumption, the spec's "excludes a provider in-session" case will fail — adjust the `owner_type:` filter to match what's stored.

- [ ] **Step 5: Run it green**

```
with-rvm bin/rspec spec/domains/assistant/tools/list_available_providers_spec.rb
```
Expected: 7 examples PASS (3 metadata + 4 execute).

- [ ] **Step 6: Rubocop**

```
with-rvm bin/rubocop app/domains/assistant/services/assistant/tools/list_available_providers.rb spec/domains/assistant/tools/list_available_providers_spec.rb
```

- [ ] **Step 7: Stage**

```
git add app/domains/assistant/services/assistant/tools/list_available_providers.rb spec/domains/assistant/tools/list_available_providers_spec.rb
```

Suggested commit: `✨ Tools::ListAvailableProviders (read, not-in-session filter)`

---

## Task 3: Register `ListAvailableProviders` in `Assistant::ToolRegistry`

**Files:**
- Modify: `app/domains/assistant/services/assistant/tool_registry.rb`
- Modify: `spec/domains/assistant/tool_registry_spec.rb`

- [ ] **Step 1: Update the spec first**

Open `spec/domains/assistant/tool_registry_spec.rb`. Adjust the existing `:session_ops`, `:session_ops`-open, and `:multi` examples so the new tool appears:

```ruby
context "category :session_ops, gate :closed" do
  it "returns read-side session tools including list_available_providers" do
    tools = described_class.for(category: :session_ops, gate: :closed)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders
    )
  end
end

context "category :session_ops, gate :open" do
  it "returns all 8 session_ops tools" do
    tools = described_class.for(category: :session_ops, gate: :open)
    expect(tools).to contain_exactly(
      Assistant::Tools::FindCustomer,
      Assistant::Tools::FindProvider,
      Assistant::Tools::FindService,
      Assistant::Tools::ListQueue,
      Assistant::Tools::ListAvailableProviders,
      Assistant::Tools::QueueCustomer,
      Assistant::Tools::StartWalkInSession,
      Assistant::Tools::FinishSession
    )
  end
end

context "category :multi, gate :open" do
  it "returns all 10 tools" do
    tools = described_class.for(category: :multi, gate: :open)
    expect(tools.size).to eq(10)
  end
end
```

- [ ] **Step 2: Run, expect failures on the count changes**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```
Expected: 3 failures (`:session_ops :closed`, `:session_ops :open`, `:multi`).

- [ ] **Step 3: Update the registry**

Edit `app/domains/assistant/services/assistant/tool_registry.rb`:

```ruby
CATEGORY_TOOLS = {
  customer_ops: %i[find_customer create_customer update_customer],
  session_ops:  %i[find_customer find_provider find_service list_queue
                   list_available_providers
                   queue_customer start_walk_in_session finish_session],
  multi:        %i[find_customer create_customer update_customer
                   find_provider find_service list_queue list_available_providers
                   queue_customer start_walk_in_session finish_session],
  out_of_scope: []
}.freeze

TOOL_CLASSES = {
  find_customer:            Assistant::Tools::FindCustomer,
  create_customer:          Assistant::Tools::CreateCustomer,
  update_customer:          Assistant::Tools::UpdateCustomer,
  find_provider:            Assistant::Tools::FindProvider,
  find_service:             Assistant::Tools::FindService,
  list_queue:               Assistant::Tools::ListQueue,
  list_available_providers: Assistant::Tools::ListAvailableProviders,
  queue_customer:           Assistant::Tools::QueueCustomer,
  start_walk_in_session:    Assistant::Tools::StartWalkInSession,
  finish_session:           Assistant::Tools::FinishSession
}.freeze
```

- [ ] **Step 4: Run green**

```
with-rvm bin/rspec spec/domains/assistant/tool_registry_spec.rb
```
Expected: all PASS.

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop app/domains/assistant/services/assistant/tool_registry.rb spec/domains/assistant/tool_registry_spec.rb
```

- [ ] **Step 6: Stage**

```
git add app/domains/assistant/services/assistant/tool_registry.rb spec/domains/assistant/tool_registry_spec.rb
```

Suggested commit: `✨ ToolRegistry: register list_available_providers (9 → 10 tools)`

---

## Task 4: Extend `Assistant::Tools::QueueCustomer` with `provider_id`

**Files:**
- Modify: `app/domains/assistant/services/assistant/tools/queue_customer.rb`
- Modify: `spec/domains/assistant/tools/queue_customer_spec.rb`

- [ ] **Step 1: Add the failing examples**

Open `spec/domains/assistant/tools/queue_customer_spec.rb`. Add these as a new context within the existing `#execute` describe block:

```ruby
context "with provider_id" do
  let!(:carl)  { create(:customer_record, name: "Carl Queue") }
  let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
  let!(:bob)   { create(:provider_profile, name: "Bob Tan") }

  it "queues the customer with the provider as owner" do
    described_class.new.execute(customer_id: carl.id, provider_id: alice.id)
    expect(Calendar::Event.order(:created_at).last.owner).to eq(alice)
  end

  it "returns the provider_code in the payload" do
    result = described_class.new.execute(customer_id: carl.id, provider_id: alice.id)
    expect(result[:provider_code]).to eq(alice.code)
  end

  it "returns provider_not_found when provider_id is invalid" do
    result = described_class.new.execute(customer_id: carl.id, provider_id: 0)
    expect(result).to include(error: "provider_not_found")
  end

  it "blocks duplicate queueing under the SAME provider" do
    described_class.new.execute(customer_id: carl.id, provider_id: alice.id)
    result = described_class.new.execute(customer_id: carl.id, provider_id: alice.id)
    expect(result).to include(error: "already_queued")
  end
end
```

Note: the "queues same customer for different providers" case from the spec is intentionally OMITTED because `Calendar::Event.verify_customer_uniqueness` (per Task 14 in the v3 plan) is today-scoped across all non-`:occured` statuses — the model will refuse. The tool's behavior here surfaces an `invalid` / `RecordInvalid` error from AR, which is acceptable; the spec does not assert otherwise.

- [ ] **Step 2: Run them red**

```
with-rvm bin/rspec spec/domains/assistant/tools/queue_customer_spec.rb
```
Expected: 4 failures — the `provider_id` param doesn't exist yet.

- [ ] **Step 3: Update the tool**

Edit `app/domains/assistant/services/assistant/tools/queue_customer.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class QueueCustomer < RubyLLM::Tool
      description "Add a customer to the waiting queue. If provider_id is given, " \
                  "queue under that provider's line; otherwise queue in the generic line."
      param :customer_id, type: :integer, required: true
      param :provider_id, type: :integer, required: false,
                          desc: "If provided, customer joins this provider's queue. " \
                                "Omit for a generic queue entry."
      param :service_codes, type: :array, required: false,
                            desc: "optional service codes to include with the queue entry"

      def self.read?  = false
      def self.write? = true

      def execute(customer_id:, provider_id: nil, service_codes: nil)
        customer = Customer::Record.find_by(id: customer_id)
        return { error: "not_found" } unless customer

        owner = resolve_owner(provider_id)
        return { error: "provider_not_found" } if provider_id && owner.nil?

        if (existing = existing_queued_event_for(customer, owner))
          return { error: "already_queued",
                   queue_position: position_of(existing) }
        end

        event = create_queue_event(customer: customer, owner: owner,
                                    service_codes: service_codes)

        payload = {
          customer_code: customer.code,
          provider_code: provider_id ? owner.code : nil,
          queue_position: position_of(event),
          summary: summary_for(customer, owner, provider_id, position_of(event))
        }
        payload.compact
      rescue ActiveRecord::RecordInvalid => e
        { error: "invalid", message: e.message }
      end

      private

      def resolve_owner(provider_id)
        return Organization.current unless provider_id

        Provider::Profile.find_by(id: provider_id)
      end

      def existing_queued_event_for(customer, owner)
        Calendar::Event.status_upcoming
                       .where(customer: customer, owner: owner)
                       .order(:starts_at)
                       .first
      end

      def create_queue_event(customer:, owner:, service_codes:)
        event = Calendar::Event.new(customer: customer, owner: owner,
                                     starts_at: Time.zone.now)
        event.queue_with_details(title: title_for(customer, service_codes))
        event.save!(context: :queue)
        event
      end

      def title_for(customer, service_codes)
        if service_codes.present?
          names = Catalog::Service.where(code: service_codes).pluck(:name)
          return names.join(", ") if names.any?
        end
        Customer.t(:appointment, name: customer.full_name)
      end

      def position_of(event)
        Calendar::Event.status_upcoming
                       .where(owner: event.owner)
                       .order(:starts_at)
                       .pluck(:id)
                       .index(event.id).to_i + 1
      end

      def summary_for(customer, owner, provider_id, position)
        if provider_id
          "#{customer.full_name} queued at position #{position} for #{owner.full_name}"
        else
          "#{customer.full_name} queued at position #{position}"
        end
      end
    end
  end
end
```

If the existing `queue_customer.rb` already has helpers with these names (from v3 Task 14), keep the same method bodies and only weave in the `owner` / `provider_id` selection. The shape above is consistent with that task's findings (uses `event.queue_with_details(...)` + `save!(context: :queue)`).

- [ ] **Step 4: Run green**

```
with-rvm bin/rspec spec/domains/assistant/tools/queue_customer_spec.rb
```
Expected: all examples PASS (existing 7 + new 4 = 11).

If the AR layer's `verify_customer_uniqueness` blocks creation in unexpected ways, the spec failures will reveal it — adjust the existing-queue check or wrap creation in a defensive rescue.

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop app/domains/assistant/services/assistant/tools/queue_customer.rb spec/domains/assistant/tools/queue_customer_spec.rb
```

- [ ] **Step 6: Stage**

```
git add app/domains/assistant/services/assistant/tools/queue_customer.rb spec/domains/assistant/tools/queue_customer_spec.rb
```

Suggested commit: `✨ QueueCustomer: optional provider_id (per-provider line)`

---

## Task 5: Append walk-in guidance to `PromptBuilder::BASE_PROMPT`

**Files:**
- Modify: `app/domains/assistant/services/assistant/prompt_builder.rb`
- Modify: `spec/domains/assistant/prompt_builder_spec.rb`

- [ ] **Step 1: Add the failing examples**

Open `spec/domains/assistant/prompt_builder_spec.rb`. Add inside the `describe "BASE_PROMPT"` block:

```ruby
it "instructs to check provider availability for walk-ins" do
  expect(described_class::BASE_PROMPT).to match(/currently_busy/i)
end

it "instructs to present numbered options when provider is busy" do
  expect(described_class::BASE_PROMPT).to match(/\(1\) Queue/i)
  expect(described_class::BASE_PROMPT).to match(/\(2\) Queue/i)
  expect(described_class::BASE_PROMPT).to match(/\(3\) Cancel/i)
end

it "instructs to use list_available_providers when no provider was named" do
  expect(described_class::BASE_PROMPT).to match(/list_available_providers/i)
end
```

- [ ] **Step 2: Run, expect failures**

```
with-rvm bin/rspec spec/domains/assistant/prompt_builder_spec.rb
```
Expected: 3 failures — the guidance isn't in `BASE_PROMPT` yet.

- [ ] **Step 3: Append to `BASE_PROMPT`**

Open `app/domains/assistant/services/assistant/prompt_builder.rb`. Append to the inside of `BASE_PROMPT` (after the existing `Rules:` block):

```ruby
BASE_PROMPT = <<~PROMPT.freeze
  You are the Care Connect staff assistant. You help staff manage customers,
  providers, and walk-in sessions in a salon/barbershop/spa.

  Rules:
  - Use the conversation history to remember IDs, codes, and prior context.
  - For WRITE actions: always summarize what you'll do and ask the user to
    confirm with "yes" before calling the tool. Never write without confirm.
  - READ tools (find_*, list_*) can be called freely without confirmation.
  - If the request is out of scope (deletion, payment capture, exports,
    refunds), refuse politely and explain what you CAN help with.
  - Be concise. Use customer/provider codes (C-XYZ, P-ABC) in replies.

  Walk-in flow:
  - When staff requests a walk-in session, always check provider availability
    first using find_provider (or list_available_providers if no provider was
    named).
  - If the chosen provider is NOT currently_busy: propose start_walk_in_session
    and ask "Confirm? (yes/no)".
  - If the chosen provider IS currently_busy: do NOT call start_walk_in_session.
    Instead, present these numbered options and wait for the staff to pick:
      (1) Queue <customer> for <provider>
      (2) Queue <customer> (any provider)
      (3) Cancel
    When staff picks 1, call queue_customer with provider_id set.
    When staff picks 2, call queue_customer with no provider_id.
    When staff picks 3, reply "Cancelled." and do nothing.
  - If no provider was named and any provider is available: pick the first one
    from list_available_providers, propose start_walk_in_session.
  - If no provider was named and none are available: present
      (1) Queue <customer> (any provider)
      (2) Cancel
PROMPT
```

Preserve any existing tweaks already present from earlier work (e.g. Task 20 added gate-aware guidance — keep that text intact).

- [ ] **Step 4: Run green**

```
with-rvm bin/rspec spec/domains/assistant/prompt_builder_spec.rb
```
Expected: 13 examples PASS (existing 10 + new 3).

- [ ] **Step 5: Rubocop**

```
with-rvm bin/rubocop app/domains/assistant/services/assistant/prompt_builder.rb spec/domains/assistant/prompt_builder_spec.rb
```

- [ ] **Step 6: Stage**

```
git add app/domains/assistant/services/assistant/prompt_builder.rb spec/domains/assistant/prompt_builder_spec.rb
```

Suggested commit: `📝 BASE_PROMPT: walk-in branching (available → start, busy → numbered options)`

---

## Task 6: Orchestrator integration spec — busy-provider fallback

**Files:**
- Modify: `spec/domains/assistant/orchestrator_spec.rb`
- Create: `spec/cassettes/assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider.yml`

This is the first LLM-touching task — needs `MISTRAL_API_KEY` + `DEEPSEEK_API_KEY` to record the cassette.

- [ ] **Step 1: Verify API keys are set**

```
printenv MISTRAL_API_KEY | head -c 10
printenv DEEPSEEK_API_KEY | head -c 10
```
If either is missing, STOP and report NEEDS_CONTEXT.

- [ ] **Step 2: Add the failing context**

Append to `spec/domains/assistant/orchestrator_spec.rb` before the final closing `end`:

```ruby
describe ".call — walk-in with busy provider falls back to numbered options" do
  let!(:john)    { create(:customer_record, name: "John Smith") }
  let!(:alice)   { create(:provider_profile, name: "Alice Cruz") }
  let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
  let!(:other)   { create(:customer_record, name: "Maria Other") }
  let!(:busy_event) do
    Calendar::Event.enqueue_and_start!(customer: other, provider: alice,
                                        title: Customer.t(:appointment, name: other.full_name))
  end

  it "asks staff to pick when provider busy, executes pick on '1'",
     vcr: { cassette_name: "assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider",
            match_requests_on: %i[method uri] } do
    described_class.call(chat: chat, message: "walk-in John with Alice for haircut")
    reply_after_turn1 = chat.reload.assistant_messages.where(role: "assistant").last.content
    expect(reply_after_turn1).to include("(1)")
    expect(reply_after_turn1).to include("(3)")
    expect(Assistant::SessionStore.pending?(chat.reload)).to be true

    upcoming_for_alice = -> { Calendar::Event.status_upcoming.where(owner: alice).count }
    in_session_count   = -> { Calendar::Event.status_in_session.count }
    before_in_session  = in_session_count.call

    expect {
      described_class.call(chat: chat, message: "1")
    }.to change { upcoming_for_alice.call }.by(1)

    expect(in_session_count.call).to eq(before_in_session)
    expect(Assistant::SessionStore.pending?(chat.reload)).to be false
  end
end
```

- [ ] **Step 3: Run it red**

```
with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb -e "walk-in with busy provider"
```
Expected: the new example FAILs — no cassette exists, the real LLM isn't called.

- [ ] **Step 4: Record the cassette**

```
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb -e "walk-in with busy provider"
```
Expected: PASS. New cassette `spec/cassettes/assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider.yml`.

Likely first-attempt issues:
- **DeepSeek tries `start_walk_in_session` first instead of branching on `find_provider`.** If observed, tighten `BASE_PROMPT` (Task 5 file): add explicit line "NEVER call start_walk_in_session when find_provider reports currently_busy=true." Re-record.
- **DeepSeek's option text varies** (uses `1.` instead of `(1)`). `OPTION_REQUEST` regex requires `(\d+)` style. If LLM doesn't follow that, tighten `BASE_PROMPT` with the exact `(1) ... (2) ... (3) ...` format.
- **Mistral classifies "1" as `:out_of_scope`.** Already handled by `Orchestrator#resolve_category` which inherits pending category when message is affirmative OR digit pick. If issue persists, expand the pending-bypass to include `ConfirmGate.option_pick?` as well.

If the bypass needs expanding, update `Orchestrator#resolve_category` so it returns the pending category when either `ConfirmGate.affirmative?(message)` OR `ConfirmGate.option_pick?(message)` is true. Re-record.

- [ ] **Step 5: Replay without recording**

```
with-rvm bin/rspec spec/domains/assistant/orchestrator_spec.rb -e "walk-in with busy provider"
```
Expected: PASS using the cassette.

- [ ] **Step 6: Stage**

```
git add spec/domains/assistant/orchestrator_spec.rb spec/cassettes/assistant/orchestrator/walk_in_busy_provider_pick_queue_for_provider.yml
```

If `Orchestrator#resolve_category` was modified, include `app/domains/assistant/services/assistant/orchestrator.rb` in the stage as well.

Suggested commit: `✅ Orchestrator: walk-in busy-provider fallback flow (cassette)`

---

## Task 7: End-to-end feature spec for walk-in busy fallback

**Files:**
- Modify: `spec/features/assistant/v3_orchestrator_flows_spec.rb`
- Create: `spec/cassettes/features/assistant/v3_walk_in_busy.yml`

- [ ] **Step 1: Add the new example to the feature spec**

Append inside the existing `describe "v3 Orchestrator end-to-end flows"` block:

```ruby
describe "Walk-in with busy provider end-to-end" do
  let!(:john)    { create(:customer_record, name: "John Smith") }
  let!(:alice)   { create(:provider_profile, name: "Alice Cruz") }
  let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
  let!(:other)   { create(:customer_record, name: "Maria Other") }
  let!(:busy_event) do
    Calendar::Event.enqueue_and_start!(customer: other, provider: alice,
                                        title: Customer.t(:appointment, name: other.full_name))
  end

  it "two-turn busy fallback ends with John queued for Alice",
     vcr: { cassette_name: "features/assistant/v3_walk_in_busy",
            match_requests_on: %i[method uri] } do
    Assistant::Orchestrator.call(chat: chat, message: "walk-in John with Alice for haircut")
    reply = chat.reload.assistant_messages.where(role: "assistant").last.content
    expect(reply).to include("(1)")

    expect {
      Assistant::Orchestrator.call(chat: chat, message: "1")
    }.to change { Calendar::Event.status_upcoming.where(owner: alice).count }.by(1)
       .and not_change { Calendar::Event.status_in_session.count }
  end
end
```

- [ ] **Step 2: Run red**

```
with-rvm bin/rspec spec/features/assistant/v3_orchestrator_flows_spec.rb -e "busy fallback"
```
Expected: FAIL — no cassette.

- [ ] **Step 3: Record**

```
DEEPSEEK_API_KEY=<key> MISTRAL_API_KEY=<key> RERECORD_CASSETTES=1 \
  with-rvm bin/rspec spec/features/assistant/v3_orchestrator_flows_spec.rb -e "busy fallback"
```
Expected: PASS, new cassette `spec/cassettes/features/assistant/v3_walk_in_busy.yml`.

This cassette should be very similar to Task 6's — same prompt, same tool flow, same fixture data structure. The only difference is which spec drives the path. If you'd rather symlink than duplicate, both cassettes are also fine; ~600 lines of YAML each is acceptable.

If Mistral / DeepSeek behaviour drifts between record attempts (LLMs are non-deterministic across model versions), accept the first stable cassette and document any oddity in a comment within the spec.

- [ ] **Step 4: Replay**

```
with-rvm bin/rspec spec/features/assistant/v3_orchestrator_flows_spec.rb
```
Expected: ALL PASS (existing 1 + new 1 = 2 examples).

- [ ] **Step 5: Full assistant suite gate**

```
with-rvm bin/rspec spec/domains/assistant/ spec/features/assistant/
```
Expected: 146 + new (~20) = ~166 examples, 0 failures, 1 pending (the existing ruby_llm leak watchdog from v3).

- [ ] **Step 6: Stage**

```
git add spec/features/assistant/v3_orchestrator_flows_spec.rb spec/cassettes/features/assistant/v3_walk_in_busy.yml
```

Suggested commit: `✅ Feature: walk-in busy-provider end-to-end (cassette)`

---

## Final acceptance criteria

- [ ] `with-rvm bin/rspec spec/domains/assistant/ spec/features/assistant/` — all green (1 pending placeholder allowed: the ruby_llm tool-leak watchdog)
- [ ] `with-rvm bin/rubocop app/domains/assistant/services/assistant/` — clean
- [ ] `Assistant::ConfirmGate` recognises bare-digit picks
- [ ] `Assistant::Tools::QueueCustomer` accepts `provider_id`
- [ ] `Assistant::Tools::ListAvailableProviders` is registered in `ToolRegistry` for `:session_ops` and `:multi`
- [ ] `BASE_PROMPT` contains the walk-in branching guidance
- [ ] Orchestrator integration spec covers the busy-fallback path
- [ ] Feature spec covers the end-to-end busy-fallback path
- [ ] Two new cassettes checked in

---

## Notes on assumptions to verify during impl

- **`Calendar::Event` polymorphic `owner_type` discriminator value** for `Provider::Profile`. Likely `"Provider::Profile"`; verify by reading `db/schema.rb` + sampling an existing record. `ListAvailableProviders` query depends on it.
- **`Calendar::Event.verify_customer_uniqueness` scope.** Today-scoped across non-`:occured`. May reject queueing the same customer for both Alice and Bob — accept the AR-level error as the floor.
- **`Customer.t(:appointment, name: ...)`** — translation key used by `Calendar::Event.enqueue!` / `enqueue_and_start!` per Task 14's findings. Use it consistently in new specs to match the production code path.

## Risks

| Risk | Mitigation |
|---|---|
| DeepSeek doesn't reliably emit `(1) ... (2) ... (3) ...` format | Tighten `BASE_PROMPT` with explicit example. Retry record. |
| LLM still calls `start_walk_in_session` on a busy provider | `start_walk_in_session` tool already returns `{error: "provider_busy"}` defensively. LLM sees error, falls back. Path is graceful but extra turn. Tighten `BASE_PROMPT` if cassette shows the pattern. |
| `Orchestrator#resolve_category` doesn't bypass classifier on digit picks | Task 6 step 4 covers the fix if needed. Same regex helper from Task 1. |
| Cassette drift on re-record (LLM nondeterminism) | Document expected drift inline; pin via `match_requests_on: %i[method uri]` (already in spec). |
