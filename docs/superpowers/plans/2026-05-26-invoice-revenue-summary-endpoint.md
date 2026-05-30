# Invoice Revenue Summary Endpoint Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `GET /api/invoices/summary` returning today's inbound paid revenue with a trailing 7-day delta and same-weekday 4-week delta.

**Architecture:** A plain Ruby query object `Commerce::InvoiceSummary` does all DB work and math; the controller action is a one-liner that calls it and renders. Money fields are serialized as `{ cents:, currency_iso: }` via `Money#to_hash` — consistent with every other money field in the API.

**Tech Stack:** Ruby on Rails, money-rails gem, RSpec + FactoryBot

---

## File Map

| Action | Path | Responsibility |
|---|---|---|
| Modify | `config/routes/api.rb` | Add `collection { get :summary }` |
| Create | `app/domains/commerce/models/invoice_summary.rb` | Query + calculation logic |
| Modify | `app/controllers/api/invoices_controller.rb` | Add `summary` action |
| Create | `spec/domains/commerce/models/invoice_summary_spec.rb` | Unit tests for the query object |
| Modify | `spec/requests/api/invoices_spec.rb` | Add request spec for `GET /api/invoices/summary` |

---

## Task 1: Add the route

**Files:**
- Modify: `config/routes/api.rb`

- [ ] **Step 1: Update the route**

Replace the invoices resource line in `config/routes/api.rb`:

```ruby
# Before
resources :invoices, only: [:index, :create, :show]

# After
resources :invoices, only: [:index, :create, :show] do
  collection { get :summary }
end
```

- [ ] **Step 2: Verify the route is registered**

```bash
with-rvm bin/rails routes | grep summary
```

Expected output includes:
```
summary_api_invoices GET /api/invoices/summary(.:format)
```

---

## Task 2: Create Commerce::InvoiceSummary (TDD)

**Files:**
- Create: `spec/domains/commerce/models/invoice_summary_spec.rb`
- Create: `app/domains/commerce/models/invoice_summary.rb`

- [ ] **Step 1: Write the failing unit tests**

Create `spec/domains/commerce/models/invoice_summary_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::InvoiceSummary do
  def paid_inbound(total_cents:, created_at:)
    create(:commerce_invoice, :paid, total_cents: total_cents, created_at: created_at)
  end

  describe "#call" do
    subject(:result) { described_class.new(date: date).call }

    let(:date) { Date.today }

    context "today_revenue" do
      it "sums paid inbound invoices created today" do
        paid_inbound(total_cents: 50_000, created_at: date.beginning_of_day + 2.hours)
        paid_inbound(total_cents: 30_000, created_at: date.beginning_of_day + 4.hours)
        expect(result[:today_revenue]).to eq({ "cents" => 80_000, "currency_iso" => "PHP" })
      end

      it "excludes outbound invoices" do
        create(:commerce_invoice, :outbound, :paid, total_cents: 10_000, created_at: date.beginning_of_day)
        expect(result[:today_revenue]["cents"]).to eq(0)
      end

      it "excludes unpaid invoices" do
        create(:commerce_invoice, :issued, total_cents: 10_000, created_at: date.beginning_of_day)
        expect(result[:today_revenue]["cents"]).to eq(0)
      end
    end

    context "trailing_7day_avg" do
      it "averages revenue over the 7 days before today" do
        # 7 days × 10_000 = 70_000 total → avg 10_000
        (1..7).each do |n|
          paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour)
        end
        expect(result[:trailing_7day_avg]["cents"]).to eq(10_000)
      end

      it "excludes today from the trailing average" do
        paid_inbound(total_cents: 999_999, created_at: date.beginning_of_day + 1.hour)
        (1..7).each do |n|
          paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour)
        end
        expect(result[:trailing_7day_avg]["cents"]).to eq(10_000)
      end
    end

    context "same_weekday_4week_avg" do
      it "averages revenue over the same weekday for 4 prior weeks" do
        # 4 Mondays (or whatever today is) × 20_000 = 80_000 → avg 20_000
        (1..4).each do |n|
          paid_inbound(total_cents: 20_000, created_at: (date - n.weeks).beginning_of_day + 1.hour)
        end
        expect(result[:same_weekday_4week_avg]["cents"]).to eq(20_000)
      end

      it "excludes other weekdays from the same-weekday average" do
        paid_inbound(total_cents: 999_999, created_at: (date - 1.day).beginning_of_day + 1.hour)
        (1..4).each do |n|
          paid_inbound(total_cents: 20_000, created_at: (date - n.weeks).beginning_of_day + 1.hour)
        end
        expect(result[:same_weekday_4week_avg]["cents"]).to eq(20_000)
      end
    end

    context "delta percentages" do
      it "computes trailing_7day_delta_pct as (today - avg) / avg * 100 rounded to 1 decimal" do
        # avg = 10_000, today = 12_000 → +20.0%
        (1..7).each { |n| paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour) }
        paid_inbound(total_cents: 12_000, created_at: date.beginning_of_day + 1.hour)
        expect(result[:trailing_7day_delta_pct]).to eq(20.0)
      end

      it "returns nil for trailing_7day_delta_pct when comparison window is empty" do
        expect(result[:trailing_7day_delta_pct]).to be_nil
      end

      it "returns -100.0 when today is zero and trailing avg is positive" do
        (1..7).each { |n| paid_inbound(total_cents: 10_000, created_at: (date - n.days).beginning_of_day + 1.hour) }
        expect(result[:trailing_7day_delta_pct]).to eq(-100.0)
      end

      it "computes same_weekday_4week_delta_pct correctly" do
        (1..4).each { |n| paid_inbound(total_cents: 10_000, created_at: (date - n.weeks).beginning_of_day + 1.hour) }
        paid_inbound(total_cents: 15_000, created_at: date.beginning_of_day + 1.hour)
        expect(result[:same_weekday_4week_delta_pct]).to eq(50.0)
      end

      it "returns nil for same_weekday_4week_delta_pct when comparison window is empty" do
        expect(result[:same_weekday_4week_delta_pct]).to be_nil
      end
    end
  end
end
```

- [ ] **Step 2: Run tests to verify they all fail**

```bash
with-rvm bin/rspec spec/domains/commerce/models/invoice_summary_spec.rb
```

Expected: all examples fail with `uninitialized constant Commerce::InvoiceSummary`.

- [ ] **Step 3: Implement Commerce::InvoiceSummary**

Create `app/domains/commerce/models/invoice_summary.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  class InvoiceSummary
    def initialize(date: Date.today)
      @date = date
    end

    def call
      today     = today_cents
      trail_avg = trailing_7day_avg_cents
      week_avg  = same_weekday_4week_avg_cents

      {
        today_revenue:                money(today),
        trailing_7day_avg:            money(trail_avg),
        trailing_7day_delta_pct:      delta_pct(today, trail_avg),
        same_weekday_4week_avg:       money(week_avg),
        same_weekday_4week_delta_pct: delta_pct(today, week_avg)
      }
    end

    private

    def base_scope
      Commerce::Invoice.inbound.paid
    end

    def today_cents
      base_scope.where(created_at: @date.all_day).sum(:total_cents)
    end

    def trailing_7day_avg_cents
      total = base_scope
        .where(created_at: (@date - 7.days).beginning_of_day..(@date - 1.day).end_of_day)
        .sum(:total_cents)
      total / 7.0
    end

    def same_weekday_4week_avg_cents
      total = (1..4).sum { |n| base_scope.where(created_at: (@date - n.weeks).all_day).sum(:total_cents) }
      total / 4.0
    end

    def money(cents)
      Money.new(cents.round).to_hash
    end

    def delta_pct(today, avg)
      return nil if avg.zero?

      ((today - avg) / avg * 100).round(1)
    end
  end
end
```

- [ ] **Step 4: Run tests to verify they all pass**

```bash
with-rvm bin/rspec spec/domains/commerce/models/invoice_summary_spec.rb
```

Expected: all examples pass.

- [ ] **Step 5: Commit**

```bash
git add app/domains/commerce/models/invoice_summary.rb spec/domains/commerce/models/invoice_summary_spec.rb
git commit -m "feat: add Commerce::InvoiceSummary query object"
```

---

## Task 3: Add controller action + request spec

**Files:**
- Modify: `app/controllers/api/invoices_controller.rb`
- Modify: `spec/requests/api/invoices_spec.rb`

- [ ] **Step 1: Write the failing request spec**

Add this describe block inside the existing `RSpec.describe "Api::InvoicesController"` in `spec/requests/api/invoices_spec.rb`, after the existing `describe "GET /api/invoices/:id"` block:

```ruby
describe "GET /api/invoices/summary" do
  it "returns 200 with today_revenue, both averages, and both deltas" do
    get "/api/invoices/summary"

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body).to include("today_revenue", "trailing_7day_avg", "trailing_7day_delta_pct",
                            "same_weekday_4week_avg", "same_weekday_4week_delta_pct")
    expect(body["today_revenue"]).to include("cents", "currency_iso")
    expect(body["today_revenue"]["currency_iso"]).to eq("PHP")
  end

  it "returns nil deltas when there is no historical revenue" do
    get "/api/invoices/summary"

    body = response.parsed_body
    expect(body["trailing_7day_delta_pct"]).to be_nil
    expect(body["same_weekday_4week_delta_pct"]).to be_nil
  end
end
```

- [ ] **Step 2: Run to verify it fails**

```bash
with-rvm bin/rspec spec/requests/api/invoices_spec.rb -e "GET /api/invoices/summary"
```

Expected: fails with `ActionController::RoutingError` or `AbstractController::ActionNotFound`.

- [ ] **Step 3: Add the summary action to the controller**

In `app/controllers/api/invoices_controller.rb`, add after the `show` action (before `create`):

```ruby
def summary
  render json: Commerce::InvoiceSummary.new(date: Date.today).call
end
```

- [ ] **Step 4: Run request specs to verify they pass**

```bash
with-rvm bin/rspec spec/requests/api/invoices_spec.rb
```

Expected: all examples pass, including the new summary specs.

- [ ] **Step 5: Run the full invoices spec suite to check for regressions**

```bash
with-rvm bin/rspec spec/requests/api/invoices_spec.rb spec/domains/commerce/models/invoice_summary_spec.rb
```

Expected: all pass.

- [ ] **Step 6: Run rubocop on changed files**

```bash
with-rvm bundle exec rubocop app/controllers/api/invoices_controller.rb app/domains/commerce/models/invoice_summary.rb
```

Fix any offenses before committing.

- [ ] **Step 7: Commit**

```bash
git add config/routes/api.rb app/controllers/api/invoices_controller.rb spec/requests/api/invoices_spec.rb
git commit -m "feat: add GET /api/invoices/summary endpoint"
```
