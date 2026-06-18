# Receipt Sequence Annual Reset Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a GoodJob cron that resets both commerce receipt number sequences to 1 on Jan 1 at midnight Manila time, across all tenant organizations.

**Architecture:** A single `Commerce::ResetReceiptSequencesJob` iterates all `Organization` records via `find_each`, switches into each tenant schema using `org.switch`, and executes `ALTER SEQUENCE … RESTART WITH 1` for both sequences. Errors are rescued per-tenant and reported via `Rails.error` without aborting the loop. The job is registered inline in GoodJob's cron config with schedule `0 16 31 12 *` (Dec 31 16:00 UTC = Jan 1 00:00 Manila, UTC+8).

**Tech Stack:** Ruby on Rails, GoodJob, PostgreSQL sequences, Apartment multi-tenancy, RSpec

---

### File Map

| Action | Path |
|--------|------|
| Create | `app/jobs/commerce/reset_receipt_sequences_job.rb` |
| Create | `spec/jobs/commerce/reset_receipt_sequences_job_spec.rb` |
| Modify | `config/initializers/good_job.rb` |

---

### Task 1: Write the failing spec

**Files:**
- Create: `spec/jobs/commerce/reset_receipt_sequences_job_spec.rb`

- [ ] **Step 1: Create the spec file**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ResetReceiptSequencesJob do
  let(:org) { Organization.find_by!(tenant_name: "acme-test-01") }

  # Advance a sequence so its current value is meaningfully above 1 before the job runs.
  def advance_sequence(name, times: 3)
    times.times { ActiveRecord::Base.connection.select_value("SELECT nextval('#{name}')") }
  end

  before do
    allow(Organization).to receive(:find_each).and_yield(org)
    org.switch do
      advance_sequence("commerce_orders_receipt_numbers_seq")
      advance_sequence("commerce_invoices_receipt_numbers_seq")
    end
  end

  it "resets commerce_orders_receipt_numbers_seq to 1" do
    described_class.perform_now
    org.switch do
      val = ActiveRecord::Base.connection.select_value(
        "SELECT nextval('commerce_orders_receipt_numbers_seq')"
      ).to_i
      expect(val).to eq(1)
    end
  end

  it "resets commerce_invoices_receipt_numbers_seq to 1" do
    described_class.perform_now
    org.switch do
      val = ActiveRecord::Base.connection.select_value(
        "SELECT nextval('commerce_invoices_receipt_numbers_seq')"
      ).to_i
      expect(val).to eq(1)
    end
  end

  it "continues processing remaining organizations when one raises" do
    bad_org = instance_double(Organization, tenant_name: "bad-tenant")
    allow(bad_org).to receive(:switch).and_raise(RuntimeError, "boom")
    allow(Organization).to receive(:find_each).and_yield(bad_org).and_yield(org)

    expect { described_class.perform_now }.not_to raise_error

    org.switch do
      val = ActiveRecord::Base.connection.select_value(
        "SELECT nextval('commerce_orders_receipt_numbers_seq')"
      ).to_i
      expect(val).to eq(1)
    end
  end

  it "reports errors via Rails.error when a tenant reset fails" do
    allow(org).to receive(:switch).and_raise(RuntimeError, "tenant down")
    expect(Rails.error).to receive(:report).with(instance_of(RuntimeError), anything)
    described_class.perform_now
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

```bash
with-rvm bundle exec rspec spec/jobs/commerce/reset_receipt_sequences_job_spec.rb --format documentation
```

Expected: 4 failures — `NameError: uninitialized constant Commerce::ResetReceiptSequencesJob`.

---

### Task 2: Implement the job

**Files:**
- Create: `app/jobs/commerce/reset_receipt_sequences_job.rb`

- [ ] **Step 3: Create the job file**

```ruby
# frozen_string_literal: true

module Commerce
  class ResetReceiptSequencesJob < ApplicationJob
    queue_as :cron

    def perform
      Organization.find_each do |org|
        org.switch do
          conn = ActiveRecord::Base.connection
          conn.execute("ALTER SEQUENCE commerce_orders_receipt_numbers_seq RESTART WITH 1")
          conn.execute("ALTER SEQUENCE commerce_invoices_receipt_numbers_seq RESTART WITH 1")
        end
      rescue => e
        Rails.error.report(e, context: { organization: org.tenant_name })
      end
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify all examples pass**

```bash
with-rvm bundle exec rspec spec/jobs/commerce/reset_receipt_sequences_job_spec.rb --format documentation
```

Expected: 4 examples, 0 failures.

- [ ] **Step 5: Run RuboCop on the new file**

```bash
with-rvm bundle exec rubocop app/jobs/commerce/reset_receipt_sequences_job.rb
```

Expected: no offenses. Fix any before proceeding.

---

### Task 3: Register the cron entry

**Files:**
- Modify: `config/initializers/good_job.rb` — add `reset_receipt_sequences` key inside `config.good_job.cron`

- [ ] **Step 6: Add the cron entry to `config/initializers/good_job.rb`**

Locate the `config.good_job.cron = {` block. It currently ends with:

```ruby
    expire_schedules: {
      class: "Calendar::ExpireSchedulesJob",
      cron: "0 16 * * *",
      queue: "cron"
    }
  }
```

Change it to:

```ruby
    expire_schedules: {
      class: "Calendar::ExpireSchedulesJob",
      cron: "0 16 * * *",
      queue: "cron"
    },
    reset_receipt_sequences: {
      class: "Commerce::ResetReceiptSequencesJob",
      cron: "0 16 31 12 *",   # Jan 1, 00:00 Manila (UTC+8)
      queue: "cron"
    }
  }
```

- [ ] **Step 7: Verify the initializer loads without error**

```bash
with-rvm bundle exec rails runner "puts Rails.application.config.good_job.cron.keys.sort"
```

Expected output includes `reset_receipt_sequences` alongside `daily_guarantee_sweep` and `expire_schedules`.

- [ ] **Step 8: Run all commerce job specs to check for regressions**

```bash
with-rvm bundle exec rspec spec/jobs/commerce/ --format progress
```

Expected: all pass, 0 failures.
