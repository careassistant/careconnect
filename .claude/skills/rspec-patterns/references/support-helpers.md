# Support Helpers Reference

Detailed documentation for `spec/support/` files. Read the relevant section
when writing a spec that uses that helper.

---

## Table of Contents

1. [DatabaseCleaner + Apartment](#databasecleaner--apartment)
2. [SubmitRequest](#submitrequest)
3. [LLMChat](#llmchat)
4. [Devise](#devise)
5. [ActiveJob / GoodJob](#activejob--goodjob)
6. [PublicActivity](#publicactivity)
7. [VCR](#vcr)
8. [WebMock](#webmock)
9. [Shoulda Matchers](#shoulda-matchers)
10. [FactoryBot](#factorybot)
11. [Capybara / System](#capybara--system)

---

## DatabaseCleaner + Apartment

**File:** `spec/support/database_cleaner.rb`

### before(:suite)

1. Cleans database with truncation
2. Sets strategy to `:transaction`
3. Creates test tenant `"acme-test-01"` via Apartment
4. Runs `CreateCommerceSequences` migration
5. Creates base `Organization.create!(name: "Acme", tenant_name: "acme-test-01")`

### around(:each)

1. Starts a DatabaseCleaner transaction
2. Switches to `"acme-test-01"` tenant (unless `:public_tenant` metadata)
3. Runs the example
4. Resets tenant to `public`
5. Rolls back the transaction

This means every test sees a clean slate with only the base Organization.

---

## SubmitRequest

**File:** `spec/support/submit_request.rb`
**Included for:** `type: :request`

Provides `submit_request(example, params:, headers:)` which parses the
HTTP method and path from the `describe` block description string.

```ruby
describe "POST /webhooks/messenger/assistant", type: :request do
  it "processes the webhook" do
    submit_request(example, params: payload)
    expect(response).to have_http_status(:ok)
  end
end
```

The helper extracts `"POST"` and `"/webhooks/messenger/assistant"` from the
describe string, then calls `post("/webhooks/messenger/assistant", params: payload)`.

---

## LLMChat

**File:** `spec/support/llm_chat.rb`
**Included for:** `type: :llm_chat`

Provides helpers for testing LLM conversations:

| Method | Purpose |
|--------|---------|
| `ask(message)` | Send a message to the chat agent, capture the reply |
| `reply` | Access the last reply (`@reply`) |
| `chat_messages_tool_calls` | Get all messages and tool calls for debugging |
| `output_replies?` | Check if replies should be printed (for VCR re-recording) |

### Usage pattern

```ruby
context "creating a provider", type: :llm_chat,
  vcr: { tag: :xrerecord, match_requests_on: %i[method uri] } do

  it "creates the provider" do
    expect do
      ask("create new pro")
      ask("juan dela cruz. catmon, malolos bulacan. michael@example.com")
      ask("yes")
    end.to change(Provider::Profile, :count).by(1)
  end
end
```

### Debugging failed LLM tests

The shared example logs chat transcripts on failure:

```ruby
after(:each) do |example|
  Rails.logger.info { chat_messages_tool_calls.join("\n") } if example.exception
end
```

---

## Devise

**File:** `spec/support/devise.rb`
**Included for:** `type: :request`

Provides `Devise::Test::IntegrationHelpers`:

```ruby
sign_in admin, scope: :admin
```

---

## ActiveJob / GoodJob

**File:** `spec/support/active_job.rb`

Provides an `around` hook for `queue_adapter` metadata that swaps the
ActiveJob adapter for the duration of the example:

```ruby
context "with real job execution", queue_adapter: :good_job do
  it "processes the job" do
    perform_enqueued_jobs
    expect(record.reload).to be_processed
  end
end
```

---

## PublicActivity

**File:** `spec/support/public_activity.rb`

PublicActivity tracking is **disabled globally** in tests. Enable per-example
with `:public_activity` metadata:

```ruby
it "tracks the creation", :public_activity do
  expect { create(:provider_profile) }
    .to change(PublicActivity::Activity, :count).by(1)
end
```

**Reminder:** Models with UUID primary keys (like `Customer::Record`) cannot
use `public_activity` or `audited` directly — those gems require integer IDs.

---

## VCR

**File:** `spec/support/vcr.rb`

| Setting | Value |
|---------|-------|
| Cassette dir | `spec/cassettes/` |
| Record mode (CI) | `:none` |
| Record mode (local) | `:once` |
| Request matching | `%i[method uri body]` |
| Filtered headers | `Authorization`, `X-Api-Key` |
| Net connect | `false` (all HTTP must be recorded) |

### Metadata tags

- `vcr: { tag: :rerecord }` — clears and re-records the cassette
- `vcr: { tag: :xrerecord }` — marks intent to rerecord (disabled)

### Environment variables

- `RERECORD_CASSETTES=1` — forces re-recording for the entire spec run

---

## WebMock

**File:** `spec/support/webmock.rb`

Disables all net connections except `localhost`. If `LLM_BASE_URL` is set
in the environment, connections to that URL are also allowed.

---

## Shoulda Matchers

**File:** `spec/support/shoulda_matchers.rb`

Integrates Shoulda::Matchers with RSpec and Rails. Available matchers:

```ruby
# Validations
it { is_expected.to validate_presence_of(:name) }
it { is_expected.to validate_uniqueness_of(:email) }

# Enums
it do
  is_expected.to define_enum_for(:status)
    .with_values(draft: "draft", pending: "pending")
    .backed_by_column_of_type(:string)
end

# Associations
it { is_expected.to belong_to(:customer) }
it { is_expected.to have_many(:line_items) }
```

---

## FactoryBot

**File:** `spec/support/factory_bot.rb`

Includes `FactoryBot::Syntax::Methods` into all specs, allowing bare
`create()`, `build()`, `build_stubbed()`, and `create_list()` calls
without the `FactoryBot.` prefix.

---

## Capybara / System

**Files:** `spec/support/capybara.rb`, `spec/support/system.rb`
**Included for:** `type: :system`

| Setting | Value |
|---------|-------|
| Driver | Selenium (Chrome) |
| Max wait time | 2 seconds |
| Test ID attribute | `data-testid` |
| Screenshot dir | `tmp/screenshots` |

Headless mode enabled via environment flags for CI/Docker.
