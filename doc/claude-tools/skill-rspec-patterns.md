/skill-creator

I want to create a SKILL called rspec-patterns.

This skill teaches Claude how to write RSpec tests for a Ruby on Rails app
the way our team does it — with real data, real DB state, factory_bot traits,
and minimal stubs or mock expectations.

Load this skill automatically when:
- Writing or reviewing RSpec tests
- Asked to add test coverage to any Ruby file
- Working inside spec/ directory
- Implementing a feature that requires tests

---

## Project Stack

This is a multi-tenant Rails app using `ros-apartment` for PostgreSQL
schema-based multi-tenancy. Each `Organization` maps to a DB schema via
its `tenant_name`.

Test toolchain:
- RSpec with `--format documentation` and `--order rand`
- factory_bot (never fixtures)
- DatabaseCleaner with `:transaction` strategy
- VCR + WebMock for HTTP recording
- Shoulda Matchers for model validations
- Capybara + Selenium Chrome for system specs
- GoodJob for background job testing
- Devise for authentication in request specs
- `pry-byebug` for debugging

Both `spec_helper` and `rails_helper` are auto-required via `.rspec`,
so individual spec files do not need `require "rails_helper"` at the top
(though the codebase includes it by convention).

---

## Core Philosophy

Tests must reflect real system behavior, not mocked behavior.
A passing test should mean the feature actually works end-to-end.
If a test only passes because we stubbed the hard parts, it proves nothing.

The hierarchy of preference:
1. Real data + real DB calls — always preferred
2. Real data + real service calls with test credentials — preferred for integrations
3. VCR cassettes — for external HTTP calls (LLM APIs, Facebook Graph API)
4. Stubs only as a last resort — only for true external I/O that cannot be avoided
   (third-party APIs with no test mode, irreversible side effects like SMS/email in prod)

---

## Multi-Tenancy in Tests

All tests run inside the `acme-test-01` tenant by default. The test suite
creates this tenant once in `before(:suite)` (in `spec/support/database_cleaner.rb`),
seeds one `Organization` record, and wraps every example in a
DatabaseCleaner transaction with `Apartment::Tenant.switch!("acme-test-01")`.

Tests that need to operate in the `public` schema (e.g., testing account
signup flows, Messenger webhooks that create new orgs) use the
`:public_tenant` metadata tag:

  context "when creating an organization", :public_tenant do
    it "creates a new tenant" do ...
  end

---

## Factories and Traits

### Always use factory_bot. Never use fixtures.

### Factory file layout
Factories are namespaced by domain, mirroring the app's module structure:

  spec/factories/
    accounts_factory.rb          # :account (top-level Devise user)
    affiliations_factory.rb      # :affiliation
    organizations_factory.rb     # :organization
    calendar/
      events_factory.rb          # :calendar_event
      schedules_factory.rb       # :calendar_schedule
      working_hour_factory.rb
    catalog/
      products_factory.rb
      services_factory.rb        # :catalog_service
    commerce/
      invoices_factory.rb        # :commerce_invoice
      orders_factory.rb          # :commerce_order
      order_items_factory.rb     # :commerce_order_item
      commissions_factory.rb     # :commerce_commission
      payments_factory.rb
    contact/
      emails_factory.rb
      numbers_factory.rb
      addresses_factory.rb
      facebook_pages_factory.rb
      messengers_factory.rb      # :contact_messenger
    conversation/
      records_factory.rb         # :conversation_record
    customer/
      records_factory.rb         # :customer_record
    patient/
      records_factory.rb
      journals_factory.rb
      clinical_tests_factory.rb
    practitioner/
      accounts_factory.rb        # :practitioner_account
      records_factory.rb
    provider/
      profiles_factory.rb        # :provider_profile

### Naming conventions
- Factory names follow `:domain_model` using underscores:
  `:commerce_order`, `:calendar_event`, `:customer_record`, `:provider_profile`
- The `class:` option is always specified with the full namespaced string:
  `class: "Commerce::Order"`
- Files are named `<plural_model>_factory.rb`

### Trait naming convention
Name traits after business states, not technical attributes:

  # WRONG — describes the data
  trait :with_paid_status
  trait :with_admin_role

  # RIGHT — describes the business state
  trait :paid
  trait :admin
  trait :pending_review
  trait :with_active_subscription

### When to add a new trait
Add a trait when:
- A test needs a model in a specific meaningful state
- The same state setup appears in more than one test
- The state represents a real domain concept (paid, cancelled, onboarded)

Never inline the state setup in the test itself if it will be reused.

### Factory patterns in this project

Transient attributes for flexible construction:

  factory :calendar_event do
    transient do
      booked_date { Time.zone.today }
      to_owner { nil }
    end
  end

Traits that override `to_create` for domain-specific save contexts:

  trait :queued_customer do
    to_create { |instance| instance.save(context: :queue) }
  end

Polymorphic factory references use array syntax:

  recipient factory: %i[customer_record]

After-create hooks for associated records:

  trait :with_organizations do
    transient { organization_count { 1 } }
    after(:create) do |account, evaluator|
      create_list(:organization, evaluator.organization_count, ...)
    end
  end

### When to update an existing factory
Update the base factory when:
- A new required field is added to the model
- A required association is added
- The factory would fail validation without the change

Update a trait when the business rules for that state change.

---

## Test Data and Context Separation

### Each context must own its data
Every describe/context block sets up only the data it needs.
Never share let definitions across unrelated contexts.
Never rely on data created in a sibling or parent context.

  # WRONG — shared let bleeds into unrelated contexts
  let(:candidate) { create(:candidate) }

  context "when hired" do
    # mutates the shared candidate — breaks other tests
    before { candidate.update!(status: :hired) }
  end

  # RIGHT — each context owns its state via traits
  context "when hired" do
    let(:candidate) { create(:candidate, :hired) }
  end

  context "when applied" do
    let(:candidate) { create(:candidate, :applied) }
  end

### Use change matcher for mutations — always
Any test that asserts a DB record changed must use the change matcher:

  # Record count
  expect { service.call }.to change(Invoice, :count).by(1)

  # Attribute value
  expect { service.call }.to change { candidate.reload.status }.to("hired")

  # State transition — assert the before and after
  expect { service.call }
    .to change { candidate.reload.status }
    .from("applied")
    .to("hired")

  # Multiple mutations — use .and chains
  it "updates candidate and creates invoice" do
    expect { service.call }
      .to change(Invoice, :count).by(1)
      .and change { candidate.reload.status }.to("hired")
  end

---

## Minimise Stubs and Expectations

### The rule
Only stub what you absolutely cannot control:
- Third-party APIs with no sandbox/test mode (prefer VCR when possible)
- Irreversible side effects (production SMS, production email delivery)
- Time (use `travel_to` — `ActiveSupport::Testing::TimeHelpers` is included globally)

### Never stub
- ActiveRecord calls — use real data
- Your own service objects — test them with real inputs
- Methods on models you own — set up the data correctly instead
- Callbacks — if the callback is inconvenient, fix the test setup

### When a stub is unavoidable — use it at the boundary only
Stub the HTTP client or the SDK method, never your own wrapper:

  # WRONG — stubs your own abstraction
  allow(StripeService).to receive(:charge).and_return(true)

  # RIGHT — stubs at the true external boundary
  allow(Stripe::Charge).to receive(:create).and_return(
    double(id: "ch_123", status: "succeeded")
  )

### Inline stub_request for non-LLM HTTP calls
For external HTTP calls that are not LLM-related (e.g., Facebook Graph API),
use WebMock's `stub_request` inline in the spec:

  stub_request(:post, "https://graph.facebook.com/v21.0/me/messages")
    .to_return(status: 200, body: '{"message_id":"mid.123"}')

### Message expectations — almost never
Use these only to assert that a side effect you cannot observe through
data actually occurred. Never use them to test your own code paths.

  # WRONG — testing through message expectation
  expect(NotificationService).to receive(:send_hired_email)
  service.call

  # RIGHT — test the observable outcome
  service.call
  expect(ActionMailer::Base.deliveries.last.to).to include(candidate.email)

---

## Describe and Context Structure

### Naming rules
- describe — the class or method under test
- context — the condition ("when", "with", "given")
- it — the expected outcome, written as a statement not a task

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

### One expectation per it block — preferred
Split multiple assertions into separate it blocks unless using
`.and` chains on change matchers for related mutations.

### Use described_class consistently
Always refer to the class under test as `described_class`, never
the literal class name inside the spec body.

### Helper methods inside describe blocks
For complex setup reused within a describe block, define a local method:

  describe "#process" do
    def build_order_with_item(attrs = {})
      order = build(:commerce_order)
      order.line_items << build(:commerce_order_item, **attrs)
      order
    end
  end

---

## RSpec Metadata Tags

This project uses several custom metadata tags. Use them correctly:

| Tag | Effect |
|---|---|
| `:public_tenant` | Skips tenant switch — test runs in the `public` schema |
| `:public_activity` | Enables `PublicActivity` tracking for the example (disabled globally) |
| `queue_adapter: :good_job` | Swaps ActiveJob adapter to `:good_job` for the example |
| `type: :llm_chat` | Includes `LLMChat` module (provides `ask`, `reply` helpers) |
| `type: :request` | Includes Devise helpers and `SubmitRequest` module |
| `type: :system` | Configures Selenium Chrome driver |
| `vcr: { tag: :rerecord }` | Clears cassette and re-records live |
| `vcr: { tag: :xrerecord }` | Marks context as "would rerecord but is disabled" |

---

## VCR and LLM Testing

### VCR configuration
- Cassette directory: `spec/cassettes/`
- Default record mode: `:none` on CI, `:once` locally
- Request matching: `%i[method uri body]` by default
- Sensitive headers (`Authorization`, `X-Api-Key`) are filtered
- `allow_http_connections_when_no_cassette: false` — all HTTP must be recorded

### Cassette naming
Cassettes are auto-named hierarchically from describe/context blocks:

  spec/cassettes/assistant/chat_ai/when_conversing_with_mistral_ai/<example>.yml

### LLM integration tests
LLM tests use the `LLMChat` module (included via `type: :llm_chat` metadata).
It provides `ask(message)` and `reply` helpers to simulate back-and-forth
conversations.

  context "when conversing with mistral ai", :mistral_ai,
    type: :llm_chat,
    vcr: { tag: :xrerecord, match_requests_on: %i[method uri] } do
    it_behaves_like "chat ai conversations"
  end

Note: LLM cassettes override `match_requests_on` to drop `body` matching,
since prompts can vary between runs.

### Re-recording cassettes

  # Re-record all cassettes for a spec
  RERECORD_CASSETTES=1 bundle exec rspec spec/ai_agents/provider/operation_agent_spec.rb

  # Or add vcr: { tag: :rerecord } to a specific example, then remove after recording

### AI agent tool specs
Individual agent tool specs (e.g., `Customer::ChatAgent::Tools::Create`)
are typed `type: :model` and test the tool's `#execute` method directly
with a real in-memory `Assistant::Chat` record — no VCR/LLM calls needed.

---

## GoodJob / Background Job Testing

### Default: test adapter with matchers
Most specs use the standard `:test` adapter. Assert job enqueuing with:

  expect { service.call }.to have_enqueued_job(MyJob).with(record.id)

### Real execution: queue_adapter: :good_job
For specs that need real GoodJob execution (testing scheduling, idempotency,
de-duplication), use the metadata tag:

  context "archiving", queue_adapter: :good_job do
    it "schedules and executes the archive job" do
      travel_to(1.day.ago) { conversation.archive_conversation }
      travel_to(Time.current) { GoodJob.perform_inline }
      expect(conversation.reload).to be_archived
    end
  end

### What to test in job specs
- `perform_now` with real data — assert DB state after
- Idempotency: running the job twice produces the same result
- Edge cases: missing record, already-processed record
- Scheduling: correct `scheduled_at` timestamp via `travel_to`

---

## Request Specs

### SubmitRequest helper
`spec/support/submit_request.rb` provides a `SubmitRequest` module
(included for `type: :request`) that parses the describe-block string:

  describe "POST /webhooks/messenger/assistant", type: :request do
    it "processes the webhook" do
      submit_request(example, params: { ... })
      expect(response).to have_http_status(:ok)
    end
  end

### Authentication
Devise auth in request specs uses:

  sign_in user, scope: :admin

---

## What to Always Test in Each Layer

### Service objects
- Happy path: correct data mutation from start state to end state
- Every explicit error condition (wrong state, missing data, failed dependency)
- Return contract: what does success look like? what does failure look like?
- Side effects: records created, jobs enqueued — via change matcher, not stubs

### Models
- Validations: what makes a record invalid — test each validation separately
- Scopes: real DB query returns correct records
- State machine transitions: valid transitions succeed, invalid ones raise
- Use `subject(:name) { build(:factory) }` for named subjects

### Controllers (request specs, not controller specs)
- Response status codes
- Response body shape (keys present, no sensitive data leaked)
- Authentication: unauthenticated returns 401, unauthorized returns 403
- Do NOT test business logic in request specs — that belongs in service specs

### Background jobs
- `perform_now` with real data — assert DB state after
- Idempotency: running the job twice produces the same result
- Edge cases: missing record, already-processed record

### AI agent tools
- Test `#execute` directly with `type: :model`
- Use real factory data, no VCR needed
- Assert DB state changes via change matchers

---

## Shared Examples — Use Sparingly

Only use shared_examples for truly identical behavior across multiple
classes (e.g., "acts as auditable", "requires authentication").
Never use them to avoid writing explicit test cases.

The main shared example in this project is `"chat ai conversations"` in
`spec/shared_examples/chat_ai_conversations.rb`, which tests 8 real
conversation flows across different LLM providers.

Use `xcontext` / `xdescribe` (not `pending`) to skip entire provider
contexts when needed.

---

## What Never Belongs in a Test

- Snapshot tests for models with changing schemas
- Stubbing ActiveRecord or your own service objects
- Message expectations to test your own code paths
- Testing implementation details of third-party libraries
- `allow_any_instance_of` except in forced-failure scenarios for transaction testing
- Using `update_column` in setup — use factories and traits instead
  (acceptable only in specs testing query/predicate methods directly)
