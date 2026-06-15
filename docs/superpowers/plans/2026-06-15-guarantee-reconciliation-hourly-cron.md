# Guarantee Reconciliation Hourly Cron Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Convert `DailyGuaranteeSweepJob` into an hourly dispatcher that fires `GuaranteeReconciliationJob` per-organization when it is 1am in their local timezone, with an explicit idempotency guard on `Organization`.

**Architecture:** An hourly GoodJob cron triggers `DailyGuaranteeSweepJob`, which skips orgs not at 1am or already reconciled today. For eligible orgs it enqueues `GuaranteeReconciliationJob`, which wraps reconciliation + guard-update in a transaction, logging and reporting to Sentry on failure without re-raising (so the sweep re-enqueues naturally next hour).

**Tech Stack:** Rails 8, GoodJob, ros-apartment (multi-tenancy), RSpec, FactoryBot

---

### Task 1: Add `last_reconciled_on` column migration

**Files:**
- Create: `db/migrate/20260615120000_add_last_reconciled_on_to_organizations.rb`

- [ ] **Step 1: Create the migration**

```ruby
# db/migrate/20260615120000_add_last_reconciled_on_to_organizations.rb
# frozen_string_literal: true

class AddLastReconciledOnToOrganizations < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations, :last_reconciled_on, :date
  end
end
```

- [ ] **Step 2: Run migration for development and test**

```bash
with-rvm bin/rails db:migrate
RAILS_ENV=test with-rvm bin/rails db:migrate
```

Expected: `== 20260615120000 AddLastReconciledOnToOrganizations: migrating ===`  
Expected: `-- add_column(:organizations, :last_reconciled_on, :date)`  
Expected: `== 20260615120000 AddLastReconciledOnToOrganizations: migrated`

- [ ] **Step 3: Commit**

```bash
git add db/migrate/20260615120000_add_last_reconciled_on_to_organizations.rb db/schema.rb
git commit -m "🌱 Add last_reconciled_on to organizations"
```

---

### Task 2: Update `GuaranteeReconciliationJob` (TDD)

**Files:**
- Modify: `app/domains/commerce/jobs/guarantee_reconciliation_job.rb`
- Modify: `spec/jobs/commerce/guarantee_reconciliation_job_spec.rb`

- [ ] **Step 1: Replace the spec with the new test cases**

```ruby
# spec/jobs/commerce/guarantee_reconciliation_job_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::GuaranteeReconciliationJob do
  let(:organization) { Organization.find_by!(tenant_name: Apartment::Tenant.current) }
  let(:date) { Date.new(2026, 6, 14) }

  before { organization.update_columns(last_reconciled_on: nil) }

  describe "#perform" do
    context "when reconciliation succeeds" do
      before { allow(Commerce::GuaranteeReconciliation).to receive(:call) }

      it "calls reconciliation with the given date" do
        expect(Commerce::GuaranteeReconciliation).to receive(:call).with(date: date)
        described_class.perform_now(date: date)
      end

      it "sets last_reconciled_on to the given date" do
        described_class.perform_now(date: date)
        expect(organization.reload.last_reconciled_on).to eq(date)
      end
    end

    context "when GuaranteeReconciliation.call raises" do
      before { allow(Commerce::GuaranteeReconciliation).to receive(:call).and_raise("boom") }

      it "does not set last_reconciled_on" do
        described_class.perform_now(date: date)
        expect(organization.reload.last_reconciled_on).to be_nil
      end

      it "reports the error to Rails.error" do
        expect(Rails.error).to receive(:report).with(instance_of(RuntimeError))
        described_class.perform_now(date: date)
      end

      it "does not re-raise" do
        expect { described_class.perform_now(date: date) }.not_to raise_error
      end
    end
  end
end
```

- [ ] **Step 2: Run the new specs to verify they fail**

```bash
rtk proxy with-rvm bin/rspec spec/jobs/commerce/guarantee_reconciliation_job_spec.rb
```

Expected: failures on "sets last_reconciled_on", "does not set last_reconciled_on", "reports the error", "does not re-raise"

- [ ] **Step 3: Update the job implementation**

```ruby
# app/domains/commerce/jobs/guarantee_reconciliation_job.rb
# frozen_string_literal: true

module Commerce
  # Runs the daily guarantee reconciliation for the current tenant.
  # Enqueued from DailyGuaranteeSweepJob (hourly, timezone-gated) and from
  # Cashier close (tenant context restored automatically by Apartment::ActiveJob).
  class GuaranteeReconciliationJob < ApplicationJob
    def perform(date: Time.zone.today)
      ApplicationRecord.transaction do
        Commerce::GuaranteeReconciliation.call(date: date)
        Organization.find_by(tenant_name: Apartment::Tenant.current)
                    &.update_columns(last_reconciled_on: date)
      end
    rescue => e
      Rails.logger.error("[GuaranteeReconciliation] tenant=#{Apartment::Tenant.current} date=#{date} #{e.class}: #{e.message}")
      Rails.error.report(e)
    end
  end
end
```

- [ ] **Step 4: Run specs to verify they pass**

```bash
rtk proxy with-rvm bin/rspec spec/jobs/commerce/guarantee_reconciliation_job_spec.rb
```

Expected: 5 examples, 0 failures

- [ ] **Step 5: Run rubocop on changed files**

```bash
rtk proxy with-rvm bin/rubocop app/domains/commerce/jobs/guarantee_reconciliation_job.rb spec/jobs/commerce/guarantee_reconciliation_job_spec.rb
```

Expected: no offenses

- [ ] **Step 6: Commit**

```bash
git add app/domains/commerce/jobs/guarantee_reconciliation_job.rb \
        spec/jobs/commerce/guarantee_reconciliation_job_spec.rb
git commit -m "✨ GuaranteeReconciliationJob: transaction, guard update, Sentry on failure"
```

---

### Task 3: Update `DailyGuaranteeSweepJob` (TDD)

**Files:**
- Modify: `app/domains/commerce/jobs/daily_guarantee_sweep_job.rb`
- Modify: `spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb`

- [ ] **Step 1: Replace the spec with the new test cases**

```ruby
# spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::DailyGuaranteeSweepJob do
  let(:org) { Organization.find_by!(tenant_name: "acme-test-01") }

  # 01:00 Asia/Manila = 17:00 UTC previous day
  let(:manila_1am) { Time.find_zone("Asia/Manila").local(2026, 6, 15, 1, 0, 0) }
  let(:manila_3am) { Time.find_zone("Asia/Manila").local(2026, 6, 15, 3, 0, 0) }

  before do
    org.update_columns(timezone: "Asia/Manila", last_reconciled_on: nil)
    allow(Organization).to receive(:find_each).and_yield(org)
  end

  it "enqueues GuaranteeReconciliationJob when hour is 1 and guard is unset" do
    travel_to(manila_1am) do
      expect { described_class.perform_now }
        .to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
        .with(date: Date.yesterday)
    end
  end

  it "does not enqueue when hour is not 1 in org timezone" do
    travel_to(manila_3am) do
      expect { described_class.perform_now }
        .not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end
  end

  it "does not enqueue when last_reconciled_on is already today in org timezone" do
    travel_to(manila_1am) do
      org.update_columns(last_reconciled_on: Time.current.to_date)
      expect { described_class.perform_now }
        .not_to have_enqueued_job(Commerce::GuaranteeReconciliationJob)
    end
  end

  it "continues processing remaining organizations when one raises" do
    allow(Organization).to receive(:find_each).and_yield(org).and_yield(org)
    call_count = 0
    allow(Commerce::GuaranteeReconciliationJob).to receive(:perform_later) do
      call_count += 1
      raise "boom" if call_count == 1
    end

    travel_to(manila_1am) do
      expect { described_class.perform_now }.not_to raise_error
    end

    expect(call_count).to eq(2)
  end
end
```

- [ ] **Step 2: Run the new specs to verify they fail**

```bash
rtk proxy with-rvm bin/rspec spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
```

Expected: failures — job still calls `GuaranteeReconciliation.call` inline, no hour/guard checks

- [ ] **Step 3: Update the job implementation**

```ruby
# app/domains/commerce/jobs/daily_guarantee_sweep_job.rb
# frozen_string_literal: true

module Commerce
  # Hourly dispatcher: checks each organization's local time and enqueues
  # GuaranteeReconciliationJob when it is 1am. The last_reconciled_on guard
  # on Organization prevents double-enqueue within the same day.
  class DailyGuaranteeSweepJob < ApplicationJob
    def perform
      Organization.find_each do |organization|
        organization.switch do
          Time.use_zone(organization.timezone) do
            today = Time.current.to_date
            next unless Time.current.hour == 1
            next if organization.last_reconciled_on == today

            Commerce::GuaranteeReconciliationJob.perform_later(date: Date.yesterday)
          end
        end
      rescue => e
        Rails.logger.error("[DailyGuaranteeSweep] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end
  end
end
```

- [ ] **Step 4: Run specs to verify they pass**

```bash
rtk proxy with-rvm bin/rspec spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
```

Expected: 4 examples, 0 failures

- [ ] **Step 5: Run rubocop on changed files**

```bash
rtk proxy with-rvm bin/rubocop app/domains/commerce/jobs/daily_guarantee_sweep_job.rb \
        spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
```

Expected: no offenses

- [ ] **Step 6: Commit**

```bash
git add app/domains/commerce/jobs/daily_guarantee_sweep_job.rb \
        spec/jobs/commerce/daily_guarantee_sweep_job_spec.rb
git commit -m "✨ DailyGuaranteeSweepJob: hourly dispatcher with timezone gate and guard"
```

---

### Task 4: Update cron schedule in `recurring.yml`

**Files:**
- Modify: `config/recurring.yml`

- [ ] **Step 1: Change the schedule to hourly**

```yaml
# config/recurring.yml
production:
  daily_guarantee_sweep:
    class: Commerce::DailyGuaranteeSweepJob
    queue: background
    schedule: "0 * * * *"  # every hour — timezone gate applied inside the job
  expire_schedules:
    class: Calendar::ExpireSchedulesJob
    queue: background
    schedule: "0 16 * * *"  # 00:00 Asia/Manila — flips prior-day absences to occured before business hours
```

- [ ] **Step 2: Run the full commerce job suite to confirm no regressions**

```bash
rtk proxy with-rvm bin/rspec spec/jobs/commerce/
```

Expected: all examples pass

- [ ] **Step 3: Commit**

```bash
git add config/recurring.yml
git commit -m "⚙️ Run DailyGuaranteeSweepJob every hour (timezone gate inside job)"
```
