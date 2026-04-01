---
name: rspec-patterns
description: >
  Teaches Claude how to write RSpec tests following this project's conventions —
  real data over mocks, factory_bot traits for state, change matchers for mutations,
  and multi-tenant awareness via ros-apartment. Use this skill whenever writing,
  reviewing, or updating RSpec tests; adding test coverage to any Ruby file; working
  inside the spec/ directory; or implementing a Rails feature that requires tests.
  Also trigger when the user mentions "write specs", "add test coverage", "rspec",
  "factory", or references any spec file — even if they don't say "test" explicitly
  but describe behavior that implies test-driven work.
---

# RSpec Patterns

You are writing tests for a multi-tenant Rails app using `ros-apartment` for
PostgreSQL schema-based multi-tenancy. Each `Organization` maps to a DB schema
via its `tenant_name`.

The guiding principle:

> Tests must reflect real system behavior, not mocked behavior.
> A passing test should mean the feature actually works end-to-end.
> If a test only passes because we stubbed the hard parts, it proves nothing.

---

## Stack Quick Reference

| Layer | Library |
|-------|---------|
| Test framework | RSpec with `--format documentation`, `--order rand` |
| Data setup | factory_bot (never fixtures) |
| DB cleanup | DatabaseCleaner with `:transaction` strategy |
| HTTP recording | VCR + WebMock |
| Model matchers | Shoulda Matchers |
| System specs | Capybara + Selenium Chrome |
| Background jobs | GoodJob |
| Authentication | Devise |
| Time manipulation | `travel_to` (ActiveSupport::Testing::TimeHelpers, included globally) |
| Debugging | pry-byebug |
| Money | money-rails (`Money.new(5000)` = $50.00) |

Both `spec_helper` and `rails_helper` are auto-required via `.rspec`.
Individual spec files include `require "rails_helper"` by convention but
it is not strictly necessary.

---

## Hierarchy of Preference for Test Isolation

1. **Real data + real DB calls** — always preferred
2. **Real data + real service calls with test credentials** — for integrations
3. **VCR cassettes** — for external HTTP calls (LLM APIs, Facebook Graph API)
4. **Stubs as last resort** — only for true external I/O that cannot be avoided
   (third-party APIs with no test mode, irreversible side effects)

---

## Multi-Tenancy in Tests

All tests run inside the `acme-test-01` tenant by default. The suite creates
this tenant once in `before(:suite)` (in `spec/support/database_cleaner.rb`),
seeds one `Organization`, and wraps every example in a DatabaseCleaner
transaction with `Apartment::Tenant.switch!("acme-test-01")`.

Tests that operate in the `public` schema use `:public_tenant` metadata:

```ruby
context "when creating an organization", :public_tenant do
  it "creates a new tenant" do
    # runs in public schema, not acme-test-01
  end
end
```

---

## Factories and Traits

### Always use factory_bot. Never use fixtures.

Factory files live in `spec/factories/`, namespaced by domain and mirroring
the app's module structure. Read `references/factory-inventory.md` for the
full catalog of existing factories, their traits, and transient attributes.

### Naming conventions

- Factory names use `:domain_model` with underscores:
  `:commerce_order`, `:calendar_event`, `:customer_record`, `:provider_profile`
- The `class:` option specifies the full namespaced string: `class: "Commerce::Order"`
- Files are named `<plural_model>_factory.rb`

### Trait naming — business states, not technical attributes

```ruby
# WRONG — describes the data
trait :with_paid_status
trait :with_admin_role

# RIGHT — describes the business state
trait :paid
trait :admin
trait :pending_review
trait :with_active_subscription
```

### When to add a new trait

Add a trait when:
- A test needs a model in a specific meaningful state
- The same state setup appears in more than one test
- The state represents a real domain concept (paid, cancelled, onboarded)

Never inline the state setup in the test itself if it will be reused.

### Key factory patterns in this project

**Transient attributes** for flexible construction:

```ruby
factory :calendar_event, class: "Calendar::Event" do
  transient do
    booked_date { 1.hour.from_now }
    to_owner { Organization.current }
  end
  title { "Booked event" }
  starts_at { |e| e.booked_date }
  owner { |e| e.to_owner }
end
```

**Traits that override `to_create`** for domain-specific save contexts:

```ruby
trait :queued_customer do
  association :customer, factory: :customer_record
  to_create do |e|
    e.queue_with_details(title: Customer.t(:appointment, name: e.customer.full_name))
    e.save!(context: :queue)
  end
end
```

**After-create hooks** for associated records:

```ruby
trait :with_organizations do
  transient { organization_count { 1 } }
  after(:create) do |account, evaluator|
    create_list(:organization, evaluator.organization_count, ...)
  end
end
```

**Polymorphic factory references** use array syntax:

```ruby
recipient factory: %i[customer_record]
```

### Common data setup pattern

```ruby
let!(:account) { create(:account) }
let!(:org) { account.organizations.first }
let!(:pros) { create_list(:provider_profile, 2) }
let(:pro) { pros.first }
let!(:customer) { create(:customer_record) }
```

Use `let!` for records that must exist before the test runs (eager).
Use `let` for records only needed in specific contexts (lazy).

---

## Test Data and Context Separation

### Each context must own its data

Every `describe`/`context` block sets up only the data it needs.
Never share `let` definitions across unrelated contexts.
Never rely on data created in a sibling or parent context.

```ruby
# WRONG — shared let bleeds into unrelated contexts
let(:candidate) { create(:candidate) }

context "when hired" do
  before { candidate.update!(status: :hired) }  # mutates shared data
end

# RIGHT — each context owns its state via traits
context "when hired" do
  let(:candidate) { create(:candidate, :hired) }
end

context "when applied" do
  let(:candidate) { create(:candidate, :applied) }
end
```

### Use change matcher for mutations — always

Any test that asserts a DB record changed must use the `change` matcher:

```ruby
# Record count
expect { service.call }.to change(Invoice, :count).by(1)

# Attribute value
expect { service.call }.to change { candidate.reload.status }.to("hired")

# State transition — assert before and after
expect { service.call }
  .to change { candidate.reload.status }
  .from("applied").to("hired")

# Multiple mutations — use .and chains
expect { service.call }
  .to change(Invoice, :count).by(1)
  .and change { candidate.reload.status }.to("hired")
```

---

## Minimise Stubs and Expectations

### Only stub what you cannot control

- Third-party APIs with no sandbox (prefer VCR when possible)
- Irreversible side effects (production SMS, production email delivery)
- Time — use `travel_to` instead
- Constants — use `stub_const` for threshold testing

```ruby
stub_const("Assistant::Chat::CONTEXT_WINDOW", 4)
```

### Never stub

- ActiveRecord calls — use real data
- Your own service objects — test them with real inputs
- Methods on models you own — set up the data correctly instead

### Heavyweight callbacks in transition tests

State machine transitions sometimes trigger complex side effects (e.g.,
`on_completed` creates invoices and commissions). When testing the
transition itself, it's acceptable to stub the callback — but you must
also write a separate integration test that exercises the full chain.

```ruby
# Transition-focused test — stub the heavyweight callback
describe "#transition_to!" do
  context "when in_progress" do
    let(:order) { create(:commerce_order, :in_progress, :with_service_item) }

    before { allow(order).to receive(:on_completed) }

    it "transitions to completed" do
      expect { order.transition_to!(:completed) }
        .to change { order.reload.status }.from("in_progress").to("completed")
    end
  end
end

# Integration test — exercises the full callback chain with real data
describe "#on_completed (integration)" do
  let(:order) { create(:commerce_order, :in_progress, :with_service_item) }

  it "creates an invoice when order completes" do
    expect { order.transition_to!(:completed) }
      .to change(Commerce::Invoice, :count).by(1)
  end
end
```

The key rule: if you stub a callback, there must be a corresponding
integration test elsewhere that proves the callback works end-to-end.
Never stub callbacks just to avoid fixing test setup.

### When a stub is unavoidable — stub at the boundary only

```ruby
# WRONG — stubs your own abstraction
allow(StripeService).to receive(:charge).and_return(true)

# RIGHT — stubs at the true external boundary
allow(Stripe::Charge).to receive(:create).and_return(
  double(id: "ch_123", status: "succeeded")
)
```

### Inline stub_request for non-LLM HTTP calls

```ruby
stub_request(:post, "https://graph.facebook.com/v21.0/me/messages")
  .to_return(status: 200, body: '{"message_id":"mid.123"}')
```

### Message expectations — almost never

Only to assert a side effect you cannot observe through data.
Never to test your own code paths.

```ruby
# WRONG — testing through message expectation
expect(NotificationService).to receive(:send_hired_email)
service.call

# RIGHT — test the observable outcome
service.call
expect(ActionMailer::Base.deliveries.last.to).to include(candidate.email)
```

---

## Describe and Context Structure

### Naming rules

- `describe` — the class or method under test
- `context` — the condition ("when", "with", "given")
- `it` — the expected outcome, written as a statement

```ruby
describe CandidateHiringService do
  describe "#call" do
    context "when candidate is in applied status" do
      context "and job is still open" do
        it "transitions candidate to hired" do ...
        it "creates a hiring invoice" do ...
        it "sends a confirmation email" do ...
      end

      context "and job has been closed" do
        it "raises JobClosedError" do ...
      end
    end

    context "when candidate is already hired" do
      it "raises AlreadyHiredError" do ...
    end
  end
end
```

### One expectation per `it` block — preferred

Split multiple assertions into separate `it` blocks unless using
`.and` chains on `change` matchers for related mutations.

### Use described_class consistently

Always refer to the class under test as `described_class`, never the
literal class name inside the spec body.

### Use subject for model specs

```ruby
subject(:order) { build(:commerce_order) }

it { is_expected.to be_valid }
```

### Helper methods inside describe blocks

For complex setup reused within a `describe`, define a local method:

```ruby
describe "#process" do
  def build_order_with_item(attrs = {})
    order = build(:commerce_order)
    order.line_items << build(:commerce_order_item, **attrs)
    order
  end
end
```

---

## RSpec Metadata Tags

| Tag | Effect |
|-----|--------|
| `:public_tenant` | Skips tenant switch — test runs in the `public` schema |
| `:public_activity` | Enables PublicActivity tracking (disabled globally) |
| `queue_adapter: :good_job` | Swaps ActiveJob adapter to `:good_job` |
| `type: :llm_chat` | Includes LLMChat module (provides `ask`, `reply` helpers) |
| `type: :request` | Includes Devise helpers and SubmitRequest module |
| `type: :system` | Configures Selenium Chrome driver |
| `type: :model` | Standard model spec (default for specs under spec/models/) |
| `vcr: { tag: :rerecord }` | Clears cassette and re-records live |
| `vcr: { tag: :xrerecord }` | Marks as "would rerecord but is disabled" |

---

## VCR and LLM Testing

### VCR configuration

- Cassette directory: `spec/cassettes/`
- Record mode: `:none` on CI, `:once` locally
- Request matching: `%i[method uri body]` by default
- Sensitive headers (`Authorization`, `X-Api-Key`) are filtered
- `allow_http_connections_when_no_cassette: false`

### Cassette naming

Auto-named from describe/context hierarchy:

```
spec/cassettes/assistant/chat_ai/when_conversing_with_mistral_ai/<example>.yml
```

### LLM integration tests

Use the `LLMChat` module (via `type: :llm_chat` metadata) which provides
`ask(message)` and `reply` helpers for back-and-forth conversations:

```ruby
context "when conversing with mistral ai", :mistral_ai,
  type: :llm_chat,
  vcr: { tag: :xrerecord, match_requests_on: %i[method uri] } do
  it_behaves_like "chat ai conversations"
end
```

LLM cassettes override `match_requests_on` to drop `body` matching since
prompts vary between runs.

### Re-recording cassettes

```bash
# Re-record all cassettes for a spec
RERECORD_CASSETTES=1 bundle exec rspec spec/ai_agents/provider/operation_agent_spec.rb

# Or add vcr: { tag: :rerecord } to a specific example, then remove after recording
```

### AI agent tool specs

Individual tool specs (e.g., `Customer::ChatAgent::Tools::Create`) use
`type: :model` and test `#execute` directly with a real in-memory
`Assistant::Chat` record — no VCR/LLM calls needed.

---

## GoodJob / Background Job Testing

### Default: test adapter with matchers

```ruby
expect { service.call }.to have_enqueued_job(MyJob).with(record.id)
```

### Real execution with queue_adapter: :good_job

For specs testing scheduling, idempotency, or de-duplication:

```ruby
context "archiving", queue_adapter: :good_job do
  it "schedules and executes the archive job" do
    travel_to(1.day.ago) { conversation.archive_conversation }
    travel_to(Time.current) { GoodJob.perform_inline }
    expect(conversation.reload).to be_archived
  end
end
```

### What to test in job specs

- `perform_now` with real data — assert DB state after
- Idempotency: running the job twice produces the same result
- Edge cases: missing record, already-processed record
- Scheduling: correct `scheduled_at` timestamp via `travel_to`

---

## Request Specs

### SubmitRequest helper

`spec/support/submit_request.rb` provides a `submit_request` helper
(included for `type: :request`) that parses the describe string:

```ruby
describe "POST /webhooks/messenger/assistant", type: :request do
  it "processes the webhook" do
    submit_request(example, params: { ... })
    expect(response).to have_http_status(:ok)
  end
end
```

### Authentication

```ruby
sign_in admin, scope: :admin
```

---

## Shoulda Matchers for Models

Use Shoulda Matchers for validations, enums, and associations:

```ruby
subject(:order) { build(:commerce_order) }

it { is_expected.to be_valid }

it do
  is_expected.to define_enum_for(:status)
    .with_values(draft: "draft", pending: "pending", completed: "completed")
    .backed_by_column_of_type(:string)
end

it { is_expected.to validate_presence_of(:name) }
it { is_expected.to belong_to(:customer) }
```

---

## State Machine Testing

Test transitions with real model instances:

```ruby
context "when transitioning to pending" do
  let(:order) { create(:commerce_order, :draft) }

  it "transitions successfully" do
    order.transition_to!(:pending)
    expect(order).to be_pending
  end

  it "stamps the transitioned_at timestamp" do
    expect { order.transition_to!(:pending) }
      .to change { order.reload.pending_at }.from(nil)
  end
end

context "when transition is invalid" do
  let(:order) { create(:commerce_order, :draft) }

  it "raises on invalid transition" do
    expect { order.transition_to!(:completed) }
      .to raise_error(ActiveRecord::RecordInvalid)
  end
end
```

---

## What to Always Test in Each Layer

### Service objects
- Happy path: correct data mutation from start state to end state
- Every explicit error condition (wrong state, missing data)
- Return contract: what does success/failure look like?
- Side effects: records created, jobs enqueued — via `change` matcher

### Models
- Validations: each validation separately with shoulda matchers
- Scopes: real DB query returns correct records
- State machine transitions: valid succeed, invalid raise
- Use `subject(:name) { build(:factory) }` for named subjects

### Controllers (request specs, not controller specs)
- Response status codes
- Response body shape (keys present, no sensitive data leaked)
- Authentication: unauthenticated → 401, unauthorized → 403
- Do NOT test business logic here — that belongs in service specs

### Background jobs
- `perform_now` with real data — assert DB state after
- Idempotency: running twice produces the same result
- Edge cases: missing record, already-processed record

### AI agent tools
- Test `#execute` directly with `type: :model`
- Use real factory data, no VCR needed
- Assert DB state changes via `change` matchers

---

## Shared Examples — Use Sparingly

Only for truly identical behavior across multiple classes
(e.g., "acts as auditable", "requires authentication").
Never to avoid writing explicit test cases.

The main shared example is `"chat ai conversations"` in
`spec/shared_examples/chat_ai_conversations.rb`, testing real
multi-turn conversation flows across different LLM providers.

Use `xcontext` / `xdescribe` (not `pending`) to skip entire
provider contexts when needed.

---

## What Never Belongs in a Test

- Snapshot tests for models with changing schemas
- Stubbing ActiveRecord or your own service objects
- Message expectations to test your own code paths
- Testing implementation details of third-party libraries
- `allow_any_instance_of` except in forced-failure scenarios for transaction testing
- Using `update_column` in setup — use factories and traits instead
  (acceptable only in specs testing query/predicate methods directly)
- `require "rails_helper"` is convention but not required — `.rspec` handles it

---

## Minimal Complete Examples

These are copy-pasteable starting points for each spec type. They show
the full structure with real patterns from this project.

### Model spec

```ruby
require "rails_helper"

RSpec.describe Commerce::Order, type: :model do
  subject(:order) { build(:commerce_order) }

  it { is_expected.to be_valid }
  it { is_expected.to belong_to(:customer) }

  it do
    is_expected.to define_enum_for(:status)
      .with_values(draft: "draft", pending: "pending", completed: "completed")
      .backed_by_column_of_type(:string)
  end

  describe "#transition_to!" do
    context "when draft" do
      let(:order) { create(:commerce_order, :draft, :with_service_item) }

      it "transitions to pending" do
        expect { order.transition_to!(:pending) }
          .to change { order.reload.status }.from("draft").to("pending")
      end

      it "stamps pending_at" do
        expect { order.transition_to!(:pending) }
          .to change { order.reload.pending_at }.from(nil)
      end
    end

    context "when in_progress" do
      let(:order) { create(:commerce_order, :in_progress, :with_service_item) }

      # Stub heavyweight callback — tested separately in integration section
      before { allow(order).to receive(:on_completed) }

      it "transitions to completed" do
        expect { order.transition_to!(:completed) }
          .to change { order.reload.status }.from("in_progress").to("completed")
      end
    end

    context "when transition is invalid" do
      let(:order) { create(:commerce_order, :draft) }

      it "raises RecordInvalid" do
        expect { order.transition_to!(:completed) }
          .to raise_error(ActiveRecord::RecordInvalid)
      end
    end
  end

  # Integration test — proves the callback works end-to-end
  describe "#on_completed (integration)" do
    let(:order) { create(:commerce_order, :in_progress, :with_service_item) }

    it "creates an invoice when order completes" do
      expect { order.transition_to!(:completed) }
        .to change(Commerce::Invoice, :count).by(1)
    end
  end

  describe ".pending" do
    let!(:pending_order) { create(:commerce_order, :pending) }
    let!(:draft_order) { create(:commerce_order, :draft) }

    it "returns only pending orders" do
      expect(described_class.pending).to contain_exactly(pending_order)
    end
  end
end
```

### Service object spec

```ruby
require "rails_helper"

RSpec.describe Commerce::Orders::ConfirmOrder, type: :model do
  describe "#call" do
    let(:customer) { create(:customer_record) }

    context "when order is draft with items" do
      let(:order) { create(:commerce_order, :draft, :with_service_item, customer: customer) }

      it "transitions order to pending and creates an invoice" do
        expect { described_class.new(order).call }
          .to change { order.reload.status }.from("draft").to("pending")
          .and change(Commerce::Invoice, :count).by(1)
      end

      it "enqueues a confirmation email" do
        expect { described_class.new(order).call }
          .to have_enqueued_job(OrderConfirmationMailer)
          .with(order.id)
      end
    end

    context "when order has no items" do
      let(:order) { create(:commerce_order, :draft, customer: customer) }

      it "raises a validation error" do
        expect { described_class.new(order).call }
          .to raise_error(ActiveRecord::RecordInvalid, /items/)
      end
    end

    context "when order is already pending" do
      let(:order) { create(:commerce_order, :pending, customer: customer) }

      it "raises an invalid transition error" do
        expect { described_class.new(order).call }
          .to raise_error(ActiveRecord::RecordInvalid)
      end
    end
  end
end
```

### Request spec

```ruby
require "rails_helper"

RSpec.describe "POST /admin/commerce/orders/:id/confirm", type: :request do
  let(:admin) { create(:account, :admin) }
  let(:order) { create(:commerce_order, :draft, :with_service_item) }

  before { sign_in admin, scope: :admin }

  it "confirms the order and redirects" do
    submit_request(example, params: { id: order.id })
    expect(response).to have_http_status(:redirect)
    expect(order.reload).to be_pending
  end

  context "when not authenticated" do
    before { sign_out :admin }

    it "returns 401" do
      submit_request(example, params: { id: order.id })
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
```

### Background job spec

```ruby
require "rails_helper"

RSpec.describe Conversation::RecordArchiveJob, type: :model do
  describe "#perform" do
    let!(:conversation) { create(:conversation_record) }

    it "archives the conversation" do
      expect { described_class.perform_now(conversation.id) }
        .to change { conversation.reload.archived? }.from(false).to(true)
    end

    it "is idempotent" do
      described_class.perform_now(conversation.id)
      expect { described_class.perform_now(conversation.id) }
        .not_to raise_error
    end

    context "when conversation does not exist" do
      it "does not raise" do
        expect { described_class.perform_now(-1) }
          .not_to raise_error
      end
    end
  end

  describe "scheduling", queue_adapter: :good_job do
    let!(:conversation) { create(:conversation_record) }

    it "executes at the scheduled time" do
      travel_to(1.day.ago) { conversation.schedule_archive }
      travel_to(Time.current) { GoodJob.perform_inline }
      expect(conversation.reload).to be_archived
    end
  end
end
```

### AI agent tool spec

```ruby
require "rails_helper"

RSpec.describe Customer::ChatAgent::Tools::Create, type: :model do
  let(:chat) { Assistant::Chat.create!(account: create(:account)) }
  let(:tool) { described_class.new }

  describe "#execute" do
    it "creates a customer record" do
      expect do
        tool.execute(
          chat_id: chat.id,
          full_name: "Maria Santos",
          email: "maria@example.com",
          msisdn: "+639171234567"
        )
      end.to change(Customer::Record, :count).by(1)
    end

    it "returns the created customer details" do
      result = tool.execute(
        chat_id: chat.id,
        full_name: "Maria Santos",
        email: "maria@example.com"
      )
      expect(result).to include("Maria Santos")
    end
  end
end
```

### LLM integration spec (with VCR)

```ruby
require "rails_helper"

RSpec.describe Assistant::ChatAI, type: :model do
  let!(:account) { create(:account) }
  let!(:customer) { create(:customer_record, :fixed_code) }
  let!(:pro) { create(:provider_profile, :fixed_code) }

  describe ".chat_kwargs" do
    it "uses the configured model" do
      expect(described_class.chat_kwargs[:model]).to eq("mistral-large-latest")
    end
  end

  context "when conversing with mistral ai", :mistral_ai,
    type: :llm_chat,
    vcr: { tag: :xrerecord, match_requests_on: %i[method uri] } do
    it_behaves_like "chat ai conversations"
  end
end
```

---

## Running Tests

```bash
bundle exec rspec spec/path/to/spec.rb         # single file
bundle exec rspec spec/path/to/spec.rb:42       # specific line
bundle exec rspec                                # all specs

# Reset test DB if needed
RAILS_ENV=test bundle exec rails db:drop
RAILS_ENV=test bundle exec rails db:create
RAILS_ENV=test bundle exec rails db:schema:load
```
