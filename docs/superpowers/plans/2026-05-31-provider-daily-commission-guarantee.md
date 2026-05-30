# Provider Daily Commission Guarantee Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Guarantee each on-time provider a per-provider daily minimum commission (default ₱500) by topping up shortfalls at day close, while flagging late providers via an AI agent tool.

**Architecture:** The 40% rate is pure catalog configuration (no code). A nightly/at-close reconciliation service sums each rostered, on-time provider's same-day commission earnings and, if below their minimum, creates a separate "guarantee" `Commerce::Commission` (debit) anchored to an org-billed source invoice — which then flows through the existing payout machinery unchanged. Lateness is recorded as an all-day `Calendar::Event` created through a new Assistant write tool.

**Tech Stack:** Rails, RSpec + FactoryBot, money-rails (PHP integer cents), ros-apartment (multi-tenant), GoodJob (recurring + async), RubyLLM (Assistant v3 dispatch/actor pipeline).

**Spec:** `docs/superpowers/specs/2026-05-30-provider-daily-commission-guarantee-design.md`

**Conventions:**
- Run Ruby via `with-rvm` (e.g. `with-rvm bundle exec rspec ...`). Binstubs need RVM sourced.
- Run a single spec: `with-rvm bundle exec rspec spec/path_spec.rb`.
- Tests always run inside the `acme-test-01` tenant (set up in `spec/support/database_cleaner.rb`).
- Commit per task using gitmoji (see git log: ✨ feature, 👔 business logic, 🗃️ schema, 📝 docs).
- Run `with-rvm bundle exec rubocop <changed files>` before each commit and fix offenses.

---

## File Structure

**Create:**
- `db/migrate/<timestamp>_add_daily_guarantee_columns.rb` — per-provider minimum + commission guarantee flag.
- `app/domains/commerce/services/guarantee_reconciliation.rb` — `Commerce::GuaranteeReconciliation` (the core service).
- `app/domains/commerce/jobs/guarantee_reconciliation_job.rb` — at-close async trigger.
- `app/domains/commerce/jobs/daily_guarantee_sweep_job.rb` — nightly cron safety net (iterates tenants).
- `app/domains/assistant/services/tools/mark_provider_late.rb` — `Assistant::Tools::MarkProviderLate`.
- `spec/domains/commerce/services/guarantee_reconciliation_spec.rb`
- `spec/jobs/commerce/guarantee_reconciliation_job_spec.rb`
- `spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb`
- `spec/domains/assistant/tools/mark_provider_late_spec.rb`

**Modify:**
- `app/domains/provider/models/profile.rb` — `monetize :daily_guarantee_minimum_cents` + `late_on?`.
- `app/domains/calendar/models/event.rb` — `LATE_MARKER_TITLE`, `late_markers` scope, `mark_late!`.
- `app/domains/commerce/models/cashier.rb` — at-close callback.
- `app/domains/assistant/services/tool_registry.rb` — register `attendance_ops` + tool.
- `app/domains/assistant/services/category_classifier.rb` — add `:attendance_ops` category + prompt.
- `app/domains/assistant/services/centroid_classifier.rb` — add `:attendance_ops` to `INTENT_CATEGORIES`.
- `app/domains/assistant/services/category_centroids.rb` — add `attendance_ops` examples.
- `config/recurring.yml` — schedule the nightly sweep.
- `spec/factories/commerce/commissions_factory.rb` — `:guarantee` trait.
- `spec/factories/calendar/events_factory.rb` — `:late_marker` trait (path may differ; see Task 2).
- `app/domains/commerce/ARCHITECTURE.md`, `app/domains/assistant/ARCHITECTURE.md` — docs.

---

## Task 1: Schema — per-provider minimum + commission guarantee flag

**Files:**
- Create: `db/migrate/<timestamp>_add_daily_guarantee_columns.rb`
- Modify: `app/domains/provider/models/profile.rb`
- Test: `spec/models/provider/profile_spec.rb`, `spec/models/commerce/commission_spec.rb`

- [ ] **Step 1: Write the failing tests**

In `spec/models/provider/profile_spec.rb`, add inside the top-level `describe`:

```ruby
describe "daily guarantee minimum" do
  it "defaults to ₱500" do
    provider = create(:provider_profile)
    expect(provider.daily_guarantee_minimum).to eq(Money.new(500_00, "PHP"))
  end

  it "is configurable per provider" do
    provider = create(:provider_profile, daily_guarantee_minimum_cents: 750_00)
    expect(provider.daily_guarantee_minimum).to eq(Money.new(750_00, "PHP"))
  end
end
```

In `spec/models/commerce/commission_spec.rb`, add:

```ruby
describe "guarantee flag" do
  it "defaults to false" do
    expect(create(:commerce_commission).guarantee).to be(false)
  end

  it "can be set true" do
    expect(create(:commerce_commission, guarantee: true).guarantee).to be(true)
  end
end
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/models/provider/profile_spec.rb spec/models/commerce/commission_spec.rb`
Expected: FAIL — `NoMethodError: undefined method 'daily_guarantee_minimum'` and unknown attribute `guarantee`.

- [ ] **Step 3: Write the migration**

Create `db/migrate/<timestamp>_add_daily_guarantee_columns.rb` (use a real timestamp, e.g. `20260531120000`):

```ruby
# frozen_string_literal: true

class AddDailyGuaranteeColumns < ActiveRecord::Migration[7.2]
  def change
    add_monetize :provider_profiles, :daily_guarantee_minimum,
      amount: {default: 500_00, null: false},
      currency: {default: "PHP", null: false}

    add_column :commerce_commissions, :guarantee, :boolean, default: false, null: false
    add_index :commerce_commissions, :guarantee
  end
end
```

> Note: `add_monetize` is provided by money-rails and creates `daily_guarantee_minimum_cents` (integer) + `daily_guarantee_minimum_currency` (string). Match the Rails version used by other migrations (check the top of any file in `db/migrate/`).

- [ ] **Step 4: Run the migration**

Run: `with-rvm bundle exec rails db:migrate && RAILS_ENV=test with-rvm bundle exec rails db:migrate`
Expected: schema updated; `db/schema.rb` now shows `daily_guarantee_minimum_cents` on `provider_profiles` and `guarantee` on `commerce_commissions`.

- [ ] **Step 5: Add the monetize macro to Provider::Profile**

In `app/domains/provider/models/profile.rb`, add near the other macros (after `audited`):

```ruby
monetize :daily_guarantee_minimum_cents
```

- [ ] **Step 6: Run the tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/models/provider/profile_spec.rb spec/models/commerce/commission_spec.rb`
Expected: PASS.

- [ ] **Step 7: Rubocop + commit**

```bash
with-rvm bundle exec rubocop db/migrate app/domains/provider/models/profile.rb
git add db/migrate db/schema.rb app/domains/provider/models/profile.rb spec/models/provider/profile_spec.rb spec/models/commerce/commission_spec.rb
git commit -m "🗃️ Add per-provider daily guarantee minimum and commission guarantee flag"
```

---

## Task 2: Calendar::Event late marker

**Files:**
- Modify: `app/domains/calendar/models/event.rb`
- Modify: `app/domains/provider/models/profile.rb`
- Test: `spec/models/calendar/event_spec.rb`, `spec/models/provider/profile_spec.rb`

- [ ] **Step 1: Write the failing tests**

In `spec/models/calendar/event_spec.rb`, add:

```ruby
describe ".mark_late!" do
  let(:provider) { create(:provider_profile) }

  it "creates an all-day late-marker event owned by the provider" do
    event = described_class.mark_late!(provider: provider, date: Date.new(2026, 5, 31))

    expect(event).to be_persisted
    expect(event.owner).to eq(provider)
    expect(event.title).to eq(described_class::LATE_MARKER_TITLE)
    expect(event.starts_at.to_date).to eq(Date.new(2026, 5, 31))
    expect(event.ends_at.to_date).to eq(Date.new(2026, 5, 31))
  end

  it "is idempotent for the same provider and date" do
    described_class.mark_late!(provider: provider, date: Date.new(2026, 5, 31))

    expect {
      described_class.mark_late!(provider: provider, date: Date.new(2026, 5, 31))
    }.not_to change(described_class.late_markers, :count)
  end
end
```

In `spec/models/provider/profile_spec.rb`, add:

```ruby
describe "#late_on?" do
  let(:provider) { create(:provider_profile) }

  it "is false when no late marker exists" do
    expect(provider.late_on?(Date.new(2026, 5, 31))).to be(false)
  end

  it "is true after the provider is marked late" do
    Calendar::Event.mark_late!(provider: provider, date: Date.new(2026, 5, 31))
    expect(provider.late_on?(Date.new(2026, 5, 31))).to be(true)
  end
end
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `with-rvm bundle exec rspec spec/models/calendar/event_spec.rb spec/models/provider/profile_spec.rb`
Expected: FAIL — `NameError: uninitialized constant LATE_MARKER_TITLE` / `undefined method 'late_on?'`.

- [ ] **Step 3: Add the constant, scope, and class method to Calendar::Event**

In `app/domains/calendar/models/event.rb`, add the constant near the top of the class body (after `class Event < ApplicationRecord`'s includes, before the enum is fine):

```ruby
LATE_MARKER_TITLE = "Late"
```

Add the scope (place it with other class-level declarations, after the validations block):

```ruby
scope :late_markers, -> { where(title: LATE_MARKER_TITLE) }
```

Add the class method (inside the class, e.g. after `self.enqueue!`):

```ruby
def self.mark_late!(provider:, date: Date.current)
  day = date.in_time_zone
  event = find_or_initialize_by(
    owner: provider,
    title: LATE_MARKER_TITLE,
    list_date: date
  )
  event.starts_at ||= day.beginning_of_day
  event.ends_at   ||= day.end_of_day
  event.save!(context: :create_overlapping_event)
  event
end
```

> The `:create_overlapping_event` context skips `verify_schedule_availability` and `verify_booked_slot_availability`, so the all-day marker never collides with working hours or the queue.

- [ ] **Step 4: Add `late_on?` to Provider::Profile**

In `app/domains/provider/models/profile.rb`, add a public instance method:

```ruby
def late_on?(date)
  Calendar::Event.late_markers.where(owner: self, list_date: date).exists?
end
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `with-rvm bundle exec rspec spec/models/calendar/event_spec.rb spec/models/provider/profile_spec.rb`
Expected: PASS.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/calendar/models/event.rb app/domains/provider/models/profile.rb
git add app/domains/calendar/models/event.rb app/domains/provider/models/profile.rb spec/models/calendar/event_spec.rb spec/models/provider/profile_spec.rb
git commit -m "✨ Add all-day late-marker Calendar::Event and Provider#late_on?"
```

---

## Task 3: GuaranteeReconciliation service

**Files:**
- Create: `app/domains/commerce/services/guarantee_reconciliation.rb`
- Modify: `spec/factories/commerce/commissions_factory.rb`
- Test: `spec/domains/commerce/services/guarantee_reconciliation_spec.rb`

- [ ] **Step 1: Add a `:guarantee` factory trait**

In `spec/factories/commerce/commissions_factory.rb`, add inside the factory block (alongside the other traits):

```ruby
trait :guarantee do
  guarantee { true }
  base_amount_cents { 0 }
  commission_rate { 0 }
  commission_amount_cents { 500_00 }
end
```

- [ ] **Step 2: Write the failing spec**

Create `spec/domains/commerce/services/guarantee_reconciliation_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::GuaranteeReconciliation do
  let(:date) { Date.current }

  # Rosters a provider by giving them a working hour for `date`'s weekday.
  def roster!(provider)
    Calendar::WorkingHour.create!(owner: provider, wday: date.wday, opening: 9, closing: 17)
  end

  # Creates a paid debit commission for `provider` dated today.
  def earn!(provider, cents)
    create(:commerce_commission, recipient: provider, direction: :debit, commission_amount_cents: cents)
  end

  def guarantee_for(provider)
    Commerce::Commission.where(recipient: provider, guarantee: true).first
  end

  describe ".call" do
    it "tops up an on-time rostered provider below their minimum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 200_00)

      described_class.call(date: date)

      guarantee = guarantee_for(provider)
      expect(guarantee).to be_present
      expect(guarantee.commission_amount).to eq(Money.new(300_00, "PHP")) # 500 - 200
      expect(guarantee.direction).to eq("debit")
      expect(guarantee.status).to eq("pending")
    end

    it "tops up a rostered, on-time provider with zero orders to the full minimum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)

      described_class.call(date: date)

      expect(guarantee_for(provider)&.commission_amount).to eq(Money.new(500_00, "PHP"))
    end

    it "does not top up when earnings meet the minimum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 600_00)

      described_class.call(date: date)

      expect(guarantee_for(provider)).to be_nil
    end

    it "skips providers flagged late" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 100_00)
      Calendar::Event.mark_late!(provider: provider, date: date)

      described_class.call(date: date)

      expect(guarantee_for(provider)).to be_nil
    end

    it "ignores providers who are not rostered" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      # no working hour, no event

      described_class.call(date: date)

      expect(guarantee_for(provider)).to be_nil
    end

    it "excludes tips and credit commissions from the earnings sum" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      create(:commerce_commission, recipient: provider, direction: :debit,
                                   commission_amount_cents: 300_00, tip_amount_cents: 1_000_00)
      create(:commerce_commission, :credit, recipient: provider, commission_amount_cents: 999_00)

      described_class.call(date: date)

      # Only the 300 debit commission counts → top up 200. Tips/credit ignored.
      expect(guarantee_for(provider).commission_amount).to eq(Money.new(200_00, "PHP"))
    end

    it "is idempotent — re-running updates the unpaid guarantee instead of duplicating" do
      provider = create(:provider_profile, daily_guarantee_minimum_cents: 500_00)
      roster!(provider)
      earn!(provider, 100_00)

      described_class.call(date: date)
      first = guarantee_for(provider)

      # More earnings arrive, then reconcile again.
      earn!(provider, 250_00)
      described_class.call(date: date)

      expect(Commerce::Commission.where(recipient: provider, guarantee: true).count).to eq(1)
      expect(first.reload.commission_amount).to eq(Money.new(150_00, "PHP")) # 500 - 350
    end
  end
end
```

- [ ] **Step 3: Run the spec to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/guarantee_reconciliation_spec.rb`
Expected: FAIL — `uninitialized constant Commerce::GuaranteeReconciliation`.

- [ ] **Step 4: Implement the service**

Create `app/domains/commerce/services/guarantee_reconciliation.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  # Computes each rostered, on-time provider's same-day commission earnings and,
  # when below their per-provider daily minimum, creates (or updates) a single
  # "guarantee" debit Commission for the shortfall. Idempotent per provider/day,
  # keyed off a per-day org-billed source invoice. Tips and credit commissions
  # are excluded from the earnings sum.
  class GuaranteeReconciliation
    PROVIDER_TYPE = "Provider::Profile"
    CURRENCY      = "PHP"

    def self.call(date: Date.current)
      new(date: date).call
    end

    def initialize(date:)
      @date = date
    end

    def call
      rostered_providers.find_each { |provider| reconcile(provider) }
    end

    private

    attr_reader :date

    def reconcile(provider)
      return if provider.late_on?(date)

      minimum   = provider.daily_guarantee_minimum
      shortfall = minimum - day_earnings(provider)
      return unless shortfall.positive?

      upsert_guarantee(provider, shortfall)
    end

    def rostered_providers
      ids = working_hour_provider_ids | scheduled_provider_ids
      Provider::Profile.where(id: ids)
    end

    def working_hour_provider_ids
      Calendar::WorkingHour
        .where(owner_type: PROVIDER_TYPE, wday: date.wday)
        .distinct.pluck(:owner_id)
    end

    def scheduled_provider_ids
      Calendar::Event
        .where(owner_type: PROVIDER_TYPE, list_date: date)
        .where.not(status: :cancelled)
        .where.not(title: Calendar::Event::LATE_MARKER_TITLE)
        .distinct.pluck(:owner_id)
    end

    def day_earnings(provider)
      cents = Commerce::Commission
        .where(recipient: provider, direction: :debit, guarantee: false)
        .where(created_at: date.all_day)
        .sum(:commission_amount_cents)
      Money.new(cents, CURRENCY)
    end

    def upsert_guarantee(provider, shortfall)
      existing = source_invoice.commissions.find_by(recipient: provider, guarantee: true)

      if existing
        return if existing.paid_amount.positive?

        existing.update!(commission_amount: shortfall)
      else
        Commerce::Commission.create!(
          recipient: provider,
          invoice: source_invoice,
          direction: :debit,
          guarantee: true,
          base_amount: Money.new(0, CURRENCY),
          commission_rate: 0,
          commission_amount: shortfall,
          tip_amount: Money.new(0, CURRENCY),
          status: :pending
        )
      end
    end

    # One inbound invoice per organization per day, billed to the Organization.
    # Anchors all of that day's guarantee commissions and provides a stable,
    # created_at-independent key for idempotency. Left :issued (never paid) so it
    # never triggers Invoice#on_paid.
    def source_invoice
      @source_invoice ||= Commerce::Invoice.find_or_create_by!(
        direction: :inbound,
        recipient: Organization.current,
        reference: "GUARANTEE-#{date.iso8601}"
      ) { |invoice| invoice.status = :issued }
    end
  end
end
```

- [ ] **Step 5: Run the spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/guarantee_reconciliation_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/commerce/services/guarantee_reconciliation.rb spec/domains/commerce/services/guarantee_reconciliation_spec.rb spec/factories/commerce/commissions_factory.rb
git add app/domains/commerce/services/guarantee_reconciliation.rb spec/domains/commerce/services/guarantee_reconciliation_spec.rb spec/factories/commerce/commissions_factory.rb
git commit -m "👔 Add Commerce::GuaranteeReconciliation daily minimum service"
```

---

## Task 4: Reconciliation job + at-close trigger (gated on last cashier)

**Files:**
- Create: `app/domains/commerce/jobs/guarantee_reconciliation_job.rb`
- Modify: `app/domains/commerce/models/cashier.rb`
- Test: `spec/jobs/commerce/guarantee_reconciliation_job_spec.rb`, `spec/models/commerce/cashier_spec.rb`

- [ ] **Step 1: Write the failing job spec**

Create `spec/jobs/commerce/guarantee_reconciliation_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::GuaranteeReconciliationJob do
  it "runs reconciliation for the given date" do
    expect(Commerce::GuaranteeReconciliation).to receive(:call).with(date: Date.new(2026, 5, 31))
    described_class.perform_now(date: Date.new(2026, 5, 31))
  end
end
```

- [ ] **Step 2: Run it to verify it fails**

Run: `with-rvm bundle exec rspec spec/jobs/commerce/guarantee_reconciliation_job_spec.rb`
Expected: FAIL — `uninitialized constant Commerce::GuaranteeReconciliationJob`.

- [ ] **Step 3: Implement the job**

Create `app/domains/commerce/jobs/guarantee_reconciliation_job.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  # Runs the daily guarantee reconciliation. Enqueued from Cashier close (in the
  # tenant context, restored automatically by Apartment::ActiveJob).
  class GuaranteeReconciliationJob < ApplicationJob
    def perform(date: Time.zone.today)
      Commerce::GuaranteeReconciliation.call(date: date)
    end
  end
end
```

- [ ] **Step 4: Run the job spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/jobs/commerce/guarantee_reconciliation_job_spec.rb`
Expected: PASS.

- [ ] **Step 5: Write the failing Cashier trigger spec**

In `spec/models/commerce/cashier_spec.rb`, add:

```ruby
describe "guarantee reconciliation on close" do
  it "enqueues reconciliation when the last open cashier closes" do
    cashier = create(:commerce_cashier) # state: open by default

    expect {
      cashier.update!(state: :closed)
    }.to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
  end

  it "does not enqueue while another cashier is still open" do
    create(:commerce_cashier) # another open cashier
    cashier = create(:commerce_cashier)

    expect {
      cashier.update!(state: :closed)
    }.not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
  end

  it "does not enqueue on non-close updates" do
    cashier = create(:commerce_cashier)

    expect {
      cashier.update!(opening_cash_cents: 1_000_00)
    }.not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
  end
end
```

> Ensure the spec file (or `spec/rails_helper.rb`) includes `ActiveJob::TestHelper`. If `have_enqueued_job` is unavailable, add `config.include ActiveJob::TestHelper` in `rails_helper.rb` and set `ActiveJob::Base.queue_adapter = :test` for these examples (or tag the group with `queue_adapter: :test`).

- [ ] **Step 6: Run it to verify it fails**

Run: `with-rvm bundle exec rspec spec/models/commerce/cashier_spec.rb -e "guarantee reconciliation on close"`
Expected: FAIL — no job enqueued.

- [ ] **Step 7: Add the at-close callback to Cashier**

In `app/domains/commerce/models/cashier.rb`, add after the associations:

```ruby
after_update_commit :reconcile_daily_guarantees, if: -> { saved_change_to_state? && closed? }
```

And add a private method (add a `private` section at the end of the class):

```ruby
private

# Only the last open cashier closing represents true end-of-day for the org,
# so the provider's full-day commission total is settled before reconciling.
def reconcile_daily_guarantees
  return if Commerce::Cashier.open.where.not(id: id).exists?

  Commerce::GuaranteeReconciliationJob.perform_later(date: Time.zone.today)
end
```

- [ ] **Step 8: Run the Cashier spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/models/commerce/cashier_spec.rb`
Expected: PASS.

- [ ] **Step 9: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/commerce/jobs/guarantee_reconciliation_job.rb app/domains/commerce/models/cashier.rb spec/jobs/commerce/guarantee_reconciliation_job_spec.rb spec/models/commerce/cashier_spec.rb
git add app/domains/commerce/jobs/guarantee_reconciliation_job.rb app/domains/commerce/models/cashier.rb spec/jobs/commerce/guarantee_reconciliation_job_spec.rb spec/models/commerce/cashier_spec.rb
git commit -m "✨ Trigger guarantee reconciliation on last cashier close"
```

---

## Task 5: Nightly cron safety net

**Files:**
- Create: `app/domains/commerce/jobs/daily_guarantee_sweep_job.rb`
- Modify: `config/recurring.yml`
- Test: `spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::DailyGuaranteeSweepJob do
  it "reconciles yesterday for each organization in its own timezone" do
    # The test tenant's organization already exists (acme-test-01).
    expect(Commerce::GuaranteeReconciliation).to receive(:call).at_least(:once) do |date:|
      expect(date).to eq(Date.yesterday)
    end

    described_class.perform_now
  end
end
```

- [ ] **Step 2: Run it to verify it fails**

Run: `with-rvm bundle exec rspec spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb`
Expected: FAIL — `uninitialized constant Commerce::DailyGuaranteeSweepJob`.

- [ ] **Step 3: Implement the sweep job**

Create `app/domains/commerce/jobs/daily_guarantee_sweep_job.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  # Nightly safety net: reconciles the just-ended day for every organization in
  # case no cashier close fired that day. Idempotent with the at-close path
  # (guarantees are keyed off a per-day org-billed source invoice), so overlap is
  # harmless. Runs from the public tenant and switches into each org explicitly.
  class DailyGuaranteeSweepJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Time.use_zone(organization.timezone) do
            Commerce::GuaranteeReconciliation.call(date: Date.yesterday)
          end
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb`
Expected: PASS.

- [ ] **Step 5: Schedule the cron**

In `config/recurring.yml`, replace the file contents with (preserving any existing commented examples is optional — add a real entry):

```yaml
production:
  daily_guarantee_sweep:
    class: Commerce::DailyGuaranteeSweepJob
    queue: background
    schedule: "0 1 * * *"
```

> `good_job` reads `config/recurring.yml`; the cron string `0 1 * * *` runs at 01:00 server time daily. The job itself rezones to each org's timezone for the `Date.yesterday` calculation.

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/commerce/jobs/daily_guarantee_sweep_job.rb spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
git add app/domains/commerce/jobs/daily_guarantee_sweep_job.rb config/recurring.yml spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
git commit -m "✨ Add nightly guarantee reconciliation cron safety net"
```

---

## Task 6: Assistant MarkProviderLate tool

**Files:**
- Create: `app/domains/assistant/services/tools/mark_provider_late.rb`
- Test: `spec/domains/assistant/tools/mark_provider_late_spec.rb`

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/assistant/tools/mark_provider_late_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::MarkProviderLate do
  subject(:tool) { described_class.new }

  it "is a non-trusted write tool" do
    expect(described_class.read?).to be(false)
    expect(described_class.write?).to be(true)
    expect(described_class.trusted?).to be(false)
  end

  it "marks the matched provider late for today and returns a summary" do
    provider = create(:provider_profile, name: "Jane Doe")

    result = tool.execute(query: "Jane")

    expect(provider.reload.late_on?(Date.current)).to be(true)
    expect(result[:provider]).to eq(provider.code)
    expect(result[:date]).to eq(Date.current.iso8601)
    expect(result[:summary]).to include("Jane Doe")
  end

  it "accepts an explicit ISO date" do
    provider = create(:provider_profile, name: "Pedro Cruz")

    tool.execute(query: "Pedro", date: "2026-05-20")

    expect(provider.late_on?(Date.new(2026, 5, 20))).to be(true)
  end

  it "returns an error when no provider matches" do
    expect(tool.execute(query: "Nonexistent ZZZ")).to eq({error: "no_matches"})
  end

  it "returns an error for an unparseable date" do
    create(:provider_profile, name: "Maria Santos")
    result = tool.execute(query: "Maria", date: "not-a-date")
    expect(result[:error]).to eq("invalid_date")
  end
end
```

- [ ] **Step 2: Run it to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/mark_provider_late_spec.rb`
Expected: FAIL — `uninitialized constant Assistant::Tools::MarkProviderLate`.

- [ ] **Step 3: Implement the tool**

Create `app/domains/assistant/services/tools/mark_provider_late.rb`:

```ruby
# frozen_string_literal: true

module Assistant
  module Tools
    class MarkProviderLate < Base
      description "Flag a provider as late (tardy) for a day. A late day disqualifies that provider's daily commission guarantee."
      param :query, type: :string, required: true, desc: "provider name fragment or code"
      param :date, type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(query:, date: nil)
        provider = Provider::Profile.hybrid_search(query, match: "name", limit: 1).first
        return {error: "no_matches"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Event.mark_late!(provider: provider, date: on)

        {
          provider: provider.code,
          date: on.iso8601,
          summary: "Marked #{provider.full_name} (#{provider.code}) late on #{on.iso8601}"
        }
      rescue Date::Error
        {error: "invalid_date", message: "Could not parse date '#{date}'"}
      end
    end
  end
end
```

> `hybrid_search` is the same lookup `Tools::FindProvider` uses. `Date.parse` raises `Date::Error` on bad input.

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tools/mark_provider_late_spec.rb`
Expected: PASS.

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/tools/mark_provider_late.rb spec/domains/assistant/services/tools/mark_provider_late_spec.rb
git add app/domains/assistant/services/tools/mark_provider_late.rb spec/domains/assistant/services/tools/mark_provider_late_spec.rb
git commit -m "✨ Add Assistant::Tools::MarkProviderLate write tool"
```

---

## Task 7: Wire `attendance_ops` into the Assistant pipeline

**Files:**
- Modify: `app/domains/assistant/services/tool_registry.rb`
- Modify: `app/domains/assistant/services/category_classifier.rb`
- Modify: `app/domains/assistant/services/centroid_classifier.rb`
- Modify: `app/domains/assistant/services/category_centroids.rb`
- Test (extend existing): `spec/domains/assistant/tool_registry_spec.rb`, and review `spec/domains/assistant/category_classifier_spec.rb`, `spec/domains/assistant/centroid_classifier_spec.rb`, `spec/domains/assistant/category_centroids_spec.rb` for hardcoded category lists.

- [ ] **Step 1: Write the failing registry spec**

Add these examples **inside** the existing `RSpec.describe Assistant::ToolRegistry do ... end` block in `spec/domains/assistant/tool_registry_spec.rb`:

```ruby
describe "attendance_ops" do
  it "maps mark_provider_late to the tool class" do
    expect(described_class::TOOL_CLASSES[:mark_provider_late]).to eq(Assistant::Tools::MarkProviderLate)
  end

  it "exposes mark_provider_late only when the gate is open" do
    open_tools   = described_class.for(category: :attendance_ops, gate: :open)
    closed_tools = described_class.for(category: :attendance_ops, gate: :closed)

    expect(open_tools).to include(Assistant::Tools::MarkProviderLate)
    expect(closed_tools).not_to include(Assistant::Tools::MarkProviderLate)
    expect(closed_tools).to include(Assistant::Tools::FindProvider) # read tool still available
  end

  it "includes mark_provider_late in the multi category" do
    expect(described_class::CATEGORY_TOOLS[:multi]).to include(:mark_provider_late)
  end
end
```

- [ ] **Step 2: Run it to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb`
Expected: FAIL — `attendance_ops` not in `CATEGORY_TOOLS`; `mark_provider_late` not in `TOOL_CLASSES`.

- [ ] **Step 3: Register the category and tool**

In `app/domains/assistant/services/tool_registry.rb`:

Add an `attendance_ops` entry to `CATEGORY_TOOLS` (place it after `report:` and before `out_of_scope:`):

```ruby
attendance_ops: %i[find_provider mark_provider_late],
```

Add `mark_provider_late` to the `multi:` array (append after `orders_summary_today`):

```ruby
        orders_summary_today
        mark_provider_late
```

Add to `TOOL_CLASSES` (append after `orders_summary_today:`):

```ruby
      mark_provider_late: Tools::MarkProviderLate
```

- [ ] **Step 4: Add the category to the classifier**

In `app/domains/assistant/services/category_classifier.rb`, add `:attendance_ops` to `CATEGORIES`:

```ruby
CATEGORIES = %i[customer_ops session_ops report attendance_ops multi meta out_of_scope].freeze
```

Add a bullet to `SYSTEM_PROMPT` (after the `report:` bullet, before `multi:`):

```
      - attendance_ops: Mark a provider as late / tardy for a day (attendance).
                        Examples: "mark Jane late today", "Pedro came in late",
                                  "flag provider P-ABC as tardy"
```

- [ ] **Step 5: Add the category to the centroid classifier and corpus**

In `app/domains/assistant/services/centroid_classifier.rb`, add `:attendance_ops` to `INTENT_CATEGORIES`:

```ruby
INTENT_CATEGORIES = %i[customer_ops session_ops report attendance_ops meta].freeze
```

In `app/domains/assistant/services/category_centroids.rb`, add an `attendance_ops` examples block to `EXAMPLES` (after the `report:` block):

```ruby
      attendance_ops: [
        "mark Jane late today",
        "Pedro came in late",
        "flag provider P-ABC as tardy",
        "Maria was late this morning",
        "mark provider late",
        "record John as late",
        "set Alice tardy for today",
        "the provider arrived late"
      ].freeze,
```

- [ ] **Step 6: Run the registry spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/assistant/tool_registry_spec.rb`
Expected: PASS.

- [ ] **Step 7: Run the full Assistant spec suite and fix any inventory assertions**

Run: `with-rvm bundle exec rspec spec/domains/assistant`
Expected: PASS. If any spec asserts a fixed tool count or category list (e.g. "16 tools", a `CATEGORIES` equality), update it to include `mark_provider_late` / `attendance_ops`. Fix and re-run until green.

- [ ] **Step 8: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/assistant/services/tool_registry.rb app/domains/assistant/services/category_classifier.rb app/domains/assistant/services/centroid_classifier.rb app/domains/assistant/services/category_centroids.rb spec/domains/assistant/tool_registry_spec.rb
git add app/domains/assistant/services/tool_registry.rb app/domains/assistant/services/category_classifier.rb app/domains/assistant/services/centroid_classifier.rb app/domains/assistant/services/category_centroids.rb spec/domains/assistant/tool_registry_spec.rb spec/domains/assistant/category_classifier_spec.rb spec/domains/assistant/centroid_classifier_spec.rb spec/domains/assistant/category_centroids_spec.rb
git commit -m "✨ Wire attendance_ops category and MarkProviderLate into Assistant pipeline"
```

---

## Task 8: Documentation

**Files:**
- Modify: `app/domains/commerce/ARCHITECTURE.md`
- Modify: `app/domains/assistant/ARCHITECTURE.md`

- [ ] **Step 1: Update the Commerce ARCHITECTURE.md**

Add a new top-level section after "Commission (`Commerce::Commission`)" core concept (and update the Schema Reference for the new `guarantee` column on `commerce_commissions` and the `daily_guarantee_minimum_cents` note for providers). Add this section:

```markdown
### Daily Commission Guarantee

On-time providers are guaranteed a per-provider daily minimum commission
(`Provider::Profile#daily_guarantee_minimum`, default ₱500). The 40% service
rate itself is plain catalog configuration (`Catalog::Service#commission_rate = 40`,
with `max_commission_rate >= 40` and provider `commission_modifier = 0`) — the
commission engine is unchanged.

`Commerce::GuaranteeReconciliation` runs when the **last** open `Commerce::Cashier`
closes (`Commerce::GuaranteeReconciliationJob`), with a nightly cron fallback
(`Commerce::DailyGuaranteeSweepJob`). For each provider rostered that day (a
`Calendar::WorkingHour` for the weekday or a non-cancelled `Calendar::Event` on
the date) and not flagged late, it sums the day's **debit, non-guarantee**
commission earnings (tips excluded) and, if below the provider's minimum, creates
a **guarantee** `Commission` (`guarantee: true`, `direction: :debit`) for the
shortfall. The guarantee is anchored to a per-day inbound source invoice billed to
the `Organization` (`reference: "GUARANTEE-<date>"`), which also serves as the
idempotency key (re-runs update the unpaid guarantee). Payout reuses the existing
`dispatch_outbound` flow unchanged.

Lateness is recorded as an all-day `Calendar::Event` (title
`Calendar::Event::LATE_MARKER_TITLE`) created via the Assistant `mark_provider_late`
tool. Default = on time; only late days are recorded.
```

In the `commerce_commissions` schema table, add a row:

```markdown
| `guarantee` | boolean | Marks a daily-minimum top-up; excluded from the earnings aggregate. Default false, indexed |
```

- [ ] **Step 2: Update the Assistant ARCHITECTURE.md**

- In "Tool inventory", bump the write count and add `mark_provider_late` to the Writes list.
- In "Category → tools", add a row:

```markdown
| `:attendance_ops` | find_provider + (writes: mark_provider_late) |
```

- In the `CategoryClassifier` / category lists, note the new `:attendance_ops` category and that `CentroidClassifier::INTENT_CATEGORIES` now includes it.

- [ ] **Step 3: Commit**

```bash
git add app/domains/commerce/ARCHITECTURE.md app/domains/assistant/ARCHITECTURE.md
git commit -m "📝 Document daily commission guarantee and attendance_ops"
```

---

## Task 9: Full-suite verification

- [ ] **Step 1: Run the touched domains' specs**

Run:
```bash
with-rvm bundle exec rspec \
  spec/models/provider/profile_spec.rb \
  spec/models/calendar/event_spec.rb \
  spec/models/commerce \
  spec/domains/commerce \
  spec/domains/assistant
```
Expected: all green. Fix any regressions before proceeding.

- [ ] **Step 2: Run rubocop across all changed files**

Run: `with-rvm bundle exec rubocop $(git diff --name-only master...HEAD | grep -E '\.rb$')`
Expected: no offenses. Fix any and amend the relevant commit or add a fixup commit.

- [ ] **Step 3: Update the graphify graph**

Run: `graphify update .`
Expected: graph refreshed for the new/modified Ruby files.

---

## Self-Review Notes (for the implementer)

- **Idempotency key is the source invoice, not `created_at`.** A guarantee created during an after-midnight cron run has a `created_at` of "today" but reconciles "yesterday"; finding it via `source_invoice.commissions` (keyed by `reference: "GUARANTEE-<date>"`) avoids that trap. Do not switch the existing-guarantee lookup to `created_at`.
- **Earnings aggregation uses `created_at` within `date.all_day`** in the current `Time.zone`. The cron wraps each org in `Time.use_zone(org.timezone)` so the day boundary is correct per tenant.
- **`add_monetize`** creates both `_cents` and `_currency` columns — don't also add them manually.
- **Tips never count** toward the floor: the earnings sum is over `commission_amount_cents` only, never `tip_amount_cents`.
- **Write-tool safety**: `MarkProviderLate.trusted?` is `false`, so it stays behind the confirmation gate (the orchestrator strips it unless the prior turn was a confirmation and the user affirmed).
