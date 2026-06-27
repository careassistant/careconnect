# Provider Commission Payouts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give back-office staff a dedicated page to view a provider's commission position (earned / paid out / outstanding), pay out a custom amount allocated oldest-first across unpaid commissions, and browse past payouts with a drill-in detail view.

**Architecture:** A new `Commerce::CommissionPayoutDispatch` service owns the oldest-first allocation — it builds one outbound payout invoice to the provider, creates a `CommissionPayout` per allocation (the existing per-payout validation guards over-allocation), and records a full cash payment which flips the invoice to `paid` and settles the commissions through the existing `Invoice#on_paid` machinery. A new `API::Providers::PayoutsController` (index/create/show) exposes summary + history + the write path. The React frontend adds a `/providers/:id/payouts` page (summary cards + history + Pay Out modal) and a `/providers/:id/payouts/:receipt` detail page. The existing dashboard is untouched.

**Tech Stack:** Rails 8, RSpec + FactoryBot, money-rails (PHP integer cents), ros-apartment (multi-tenant), React + TypeScript, React Query, Catalyst UI components, Jest + React Testing Library, Tailwind with `cc-` design tokens.

**Spec:** `docs/superpowers/specs/2026-06-26-provider-commission-payouts-design.md`

## Global Constraints

- Run Ruby via `with-rvm` (RVM is not auto-sourced). Single spec: `with-rvm bundle exec rspec <path>`. Binstubs need RVM sourced.
- Tests always run inside the `acme-test-01` tenant (set up in `spec/support/database_cleaner.rb`).
- Frontend tests: `yarn jest <path>` (or `npx jest <path>`). Follow the jest-rtl-patterns skill — manual CJS mocks via `jest.mock(...)` + `require(...)`, real component rendering, user-centric assertions.
- Money is serialized as `{ cents, currency_iso }` via `Money#to_hash.transform_keys(&:to_s)` (matches the existing `MoneyValue` TS type).
- Only `:cash` payment is accepted this iteration; the method selector renders other options disabled.
- Outstanding/earnings count **debit, non-cancelled** commissions only; `remaining_amount` and `total_payout_amount` (which include tips) are the payout-side source of truth.
- Commit per task with a gitmoji message (✨ feature, 👔 business logic, 📝 docs). Run `with-rvm bundle exec rubocop <changed ruby files>` before each Ruby commit and fix offenses on lines you authored. Do NOT add any "Co-Authored-By" trailer.
- Provider factory names must be two words (last-name validation); `Faker::Name.name` and explicit `"Jane Doe"` both satisfy this. Use the `:without_default_working_hours` trait in specs that don't need working hours.

---

## File Structure

**Create (backend):**
- `app/domains/commerce/services/commission_payout_dispatch.rb` — `Commerce::CommissionPayoutDispatch` (allocation + invoice + payouts + cash payment).
- `app/controllers/api/providers/payouts_controller.rb` — `API::Providers::PayoutsController` (index/create/show).
- `spec/domains/commerce/services/commission_payout_dispatch_spec.rb`
- `spec/requests/api/providers/payouts_spec.rb`

**Modify (backend):**
- `config/routes/api.rb` — nest `resources :payouts` under `providers`.

**Create (frontend):**
- `app/frontend/features/Provider/Payouts/useProviderPayouts.ts` — types + index hook.
- `app/frontend/features/Provider/Payouts/usePayoutDetail.ts` — detail hook.
- `app/frontend/features/Provider/Payouts/useCreatePayout.ts` — create mutation.
- `app/frontend/features/Provider/Payouts/ProviderPayoutsSummary.tsx` — three summary cards.
- `app/frontend/features/Provider/Payouts/ProviderPayoutsHistory.tsx` — payout history table.
- `app/frontend/features/Provider/Payouts/PayOutDialog.tsx` — Pay Out modal.
- `app/frontend/features/Provider/Payouts/PayoutDetail.tsx` — settled-commissions detail.
- `app/frontend/pages/ProviderPayoutsPage.tsx`
- `app/frontend/pages/ProviderPayoutDetailPage.tsx`
- `app/frontend/features/Provider/Payouts/__tests__/useCreatePayout.test.ts`
- `app/frontend/features/Provider/Payouts/__tests__/ProviderPayoutsSummary.test.tsx`
- `app/frontend/features/Provider/Payouts/__tests__/PayOutDialog.test.tsx`
- `app/frontend/features/Provider/Payouts/__tests__/PayoutDetail.test.tsx`

**Modify (frontend):**
- `app/frontend/App.tsx` — add the two routes.

---

## Task 1: `Commerce::CommissionPayoutDispatch` service

**Files:**
- Create: `app/domains/commerce/services/commission_payout_dispatch.rb`
- Test: `spec/domains/commerce/services/commission_payout_dispatch_spec.rb`

**Interfaces:**
- Consumes: `Commerce::Commission` (`#remaining_amount`, `#total_payout_amount`, scopes `.debit`), `Commerce::Invoice` (`direction: :outbound`, `#issued!`, `payments.in_full_cash!`), `Commerce::CommissionPayout` (validations), `Commerce::InvoiceItem` (`kind: :commission`).
- Produces: `Commerce::CommissionPayoutDispatch.new(provider:, amount:, payment_method: :cash).call → Commerce::Invoice` (paid outbound invoice). Error classes: `AmountInvalid`, `AmountExceedsOutstanding`, `PaymentMethodUnsupported` (all subclasses of `StandardError`, namespaced under the service).

- [ ] **Step 1: Write the failing spec**

Create `spec/domains/commerce/services/commission_payout_dispatch_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::CommissionPayoutDispatch do
  let(:provider) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

  # Creates an unpaid debit commission of `cents` for the provider.
  def earn!(cents, created_at: Time.current)
    create(:commerce_commission,
      recipient: provider, direction: :debit, status: :pending,
      commission_amount_cents: cents, tip_amount_cents: 0, created_at: created_at)
  end

  def money(cents) = Money.new(cents, "PHP")

  describe "#call" do
    it "allocates oldest-first, leaving the last commission partial" do
      old = earn!(500_00, created_at: 2.days.ago)
      mid = earn!(500_00, created_at: 1.day.ago)
      recent = earn!(500_00, created_at: Time.current)

      invoice = described_class.new(provider: provider, amount: money(1_200_00)).call

      expect(invoice).to be_paid
      expect(invoice.direction).to eq("outbound")
      expect(old.reload.paid_amount).to eq(money(500_00))
      expect(mid.reload.paid_amount).to eq(money(500_00))
      expect(recent.reload.paid_amount).to eq(money(200_00)) # 1200 - 500 - 500
    end

    it "marks fully-covered commissions paid and partials partially_paid" do
      old = earn!(500_00, created_at: 2.days.ago)
      recent = earn!(500_00, created_at: Time.current)

      described_class.new(provider: provider, amount: money(700_00)).call

      expect(old.reload.status).to eq("paid")
      expect(recent.reload.status).to eq("partially_paid")
    end

    it "settles all commissions when paying the full outstanding" do
      a = earn!(300_00)
      b = earn!(200_00)

      invoice = described_class.new(provider: provider, amount: money(500_00)).call

      expect(invoice.commission_payouts.count).to eq(2)
      expect(a.reload).to be_paid
      expect(b.reload).to be_paid
      expect(invoice.total).to eq(money(500_00))
    end

    it "raises AmountExceedsOutstanding when amount exceeds the total remaining" do
      earn!(300_00)

      expect {
        described_class.new(provider: provider, amount: money(400_00)).call
      }.to raise_error(described_class::AmountExceedsOutstanding)
    end

    it "raises AmountInvalid for a non-positive amount" do
      earn!(300_00)

      expect {
        described_class.new(provider: provider, amount: money(0)).call
      }.to raise_error(described_class::AmountInvalid)
    end

    it "raises PaymentMethodUnsupported for a non-cash method" do
      earn!(300_00)

      expect {
        described_class.new(provider: provider, amount: money(100_00), payment_method: :card).call
      }.to raise_error(described_class::PaymentMethodUnsupported)
    end

    it "ignores cancelled and credit commissions" do
      create(:commerce_commission, :cancelled, recipient: provider, commission_amount_cents: 900_00)
      create(:commerce_commission, :credit, recipient: provider, commission_amount_cents: 900_00)
      earn!(200_00)

      expect {
        described_class.new(provider: provider, amount: money(300_00)).call
      }.to raise_error(described_class::AmountExceedsOutstanding) # only 200 is payable
    end
  end
end
```

- [ ] **Step 2: Run the spec to verify it fails**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/commission_payout_dispatch_spec.rb`
Expected: FAIL — `uninitialized constant Commerce::CommissionPayoutDispatch`.

- [ ] **Step 3: Implement the service**

Create `app/domains/commerce/services/commission_payout_dispatch.rb`:

```ruby
# frozen_string_literal: true

module Commerce
  # Pays a provider a custom amount, allocated oldest-first across their unpaid
  # debit commissions. Builds one outbound payout invoice, creates a CommissionPayout
  # per allocation (the model's amount_does_not_exceed_remaining validation guards each),
  # and records a full cash payment which flips the invoice to :paid → Invoice#on_paid
  # → settle_commissions!. Tips are included via Commission#remaining_amount.
  class CommissionPayoutDispatch < ApplicationBase
    AmountInvalid             = Class.new(StandardError)
    AmountExceedsOutstanding  = Class.new(StandardError)
    PaymentMethodUnsupported  = Class.new(StandardError)

    option :provider
    option :amount # Money
    option :payment_method, default: -> { :cash }

    def call
      validate!
      ApplicationRecord.transaction do
        invoice = build_invoice
        allocate.each do |commission, portion|
          Commerce::CommissionPayout.create!(commission: commission, invoice: invoice, amount: portion)
        end
        invoice.payments.in_full_cash!
        invoice
      end
    end

    private

    def validate!
      raise PaymentMethodUnsupported unless payment_method.to_sym == :cash
      raise AmountInvalid unless amount.positive?
      raise AmountExceedsOutstanding if amount > outstanding
    end

    def build_invoice
      invoice = Commerce::Invoice.create!(direction: :outbound, recipient: provider)
      invoice.invoice_items.create!(kind: :commission, amount: amount, description: "Commission payout")
      invoice.update!(subtotal: amount, total: amount)
      invoice.issued!
      invoice
    end

    # Greedily assigns min(remaining, amount_left) oldest-first until the amount is spent.
    def allocate
      left = amount
      unpaid_commissions.each_with_object([]) do |commission, acc|
        break acc unless left.positive?

        portion = [commission.remaining_amount, left].min
        acc << [commission, portion]
        left -= portion
      end
    end

    def outstanding
      unpaid_commissions.sum(Money.new(0, currency)) { |c| c.remaining_amount }
    end

    def unpaid_commissions
      @unpaid_commissions ||= Commerce::Commission.debit
        .where(recipient: provider)
        .where.not(status: :cancelled)
        .order(created_at: :asc)
        .select { |commission| commission.remaining_amount.positive? }
    end

    def currency
      amount.currency
    end
  end
end
```

- [ ] **Step 4: Run the spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/domains/commerce/services/commission_payout_dispatch_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/domains/commerce/services/commission_payout_dispatch.rb spec/domains/commerce/services/commission_payout_dispatch_spec.rb
git add app/domains/commerce/services/commission_payout_dispatch.rb spec/domains/commerce/services/commission_payout_dispatch_spec.rb
git commit -m "👔 Add Commerce::CommissionPayoutDispatch oldest-first payout service"
```

---

## Task 2: Routes + `PayoutsController#create`

**Files:**
- Modify: `config/routes/api.rb`
- Create: `app/controllers/api/providers/payouts_controller.rb`
- Test: `spec/requests/api/providers/payouts_spec.rb`

**Interfaces:**
- Consumes: `Commerce::CommissionPayoutDispatch` (Task 1).
- Produces: `POST /api/providers/:provider_id/payouts` accepting `{ amount_cents:, payment: { method: } }`, returning the created payout serialized as `{ receipt, date, amount, method, status, provider: { code, name }, settled: [...] }` with status `:created`. Routes also declare `index` and `show` (implemented in Tasks 3–4).

- [ ] **Step 1: Add the nested route**

In `config/routes/api.rb`, inside the `resources :providers ... do` block (after the `working_hours` nested resource), add:

```ruby
    resources :payouts, only: [:index, :create, :show], module: :providers
```

The full providers block becomes:

```ruby
  resources :providers, only: [:index, :show, :create, :update, :destroy] do
    member { get :earnings, to: "providers/earnings#show" }
    resources :working_hours,
      only: [:index, :create, :update, :destroy],
      module: :providers
    resources :payouts, only: [:index, :create, :show], module: :providers
  end
```

- [ ] **Step 2: Write the failing request spec**

Create `spec/requests/api/providers/payouts_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Providers::PayoutsController", type: :request do
  let(:account)  { create(:account) }
  let(:provider) { create(:provider_profile, :without_default_working_hours, name: "Jane Doe") }

  before { sign_in account }

  def earn!(cents, created_at: Time.current)
    create(:commerce_commission,
      recipient: provider, direction: :debit, status: :pending,
      commission_amount_cents: cents, tip_amount_cents: 0, created_at: created_at)
  end

  describe "POST /api/providers/:provider_id/payouts" do
    it "creates a paid outbound payout and settles commissions" do
      earn!(500_00, created_at: 2.days.ago)
      earn!(500_00)

      expect {
        post "/api/providers/#{provider.id}/payouts",
          params: {amount_cents: 700_00, payment: {method: "cash"}}
      }.to change { Commerce::Invoice.outbound.count }.by(1)

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body["status"]).to eq("paid")
      expect(body["amount"]).to eq({"cents" => 700_00, "currency_iso" => "PHP"})
      expect(body["settled"].size).to eq(2)
    end

    it "returns 422 when the amount exceeds outstanding" do
      earn!(300_00)

      post "/api/providers/#{provider.id}/payouts",
        params: {amount_cents: 400_00, payment: {method: "cash"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_exceeds_outstanding")
    end

    it "returns 422 for a non-positive amount" do
      earn!(300_00)

      post "/api/providers/#{provider.id}/payouts",
        params: {amount_cents: 0, payment: {method: "cash"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("amount_invalid")
    end

    it "returns 422 for an unsupported payment method" do
      earn!(300_00)

      post "/api/providers/#{provider.id}/payouts",
        params: {amount_cents: 100_00, payment: {method: "card"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("payment_method_unsupported")
    end

    it "returns 404 for an unknown provider" do
      post "/api/providers/0/payouts", params: {amount_cents: 100_00, payment: {method: "cash"}}

      expect(response).to have_http_status(:not_found)
    end
  end
end
```

- [ ] **Step 3: Run the request spec to verify it fails**

Run: `with-rvm bundle exec rspec spec/requests/api/providers/payouts_spec.rb`
Expected: FAIL — `uninitialized constant API::Providers::PayoutsController` (routing error).

- [ ] **Step 4: Implement the controller (create + serialization helpers)**

Create `app/controllers/api/providers/payouts_controller.rb`:

```ruby
# frozen_string_literal: true

module API
  module Providers
    class PayoutsController < API::BaseController
      before_action :set_provider

      def create
        invoice = Commerce::CommissionPayoutDispatch.new(
          provider: @provider,
          amount: Money.new(payout_params[:amount_cents].to_i, "PHP"),
          payment_method: payout_params.dig(:payment, :method).to_s
        ).call

        render json: payout_detail(invoice), status: :created
      rescue Commerce::CommissionPayoutDispatch::AmountInvalid
        render_error(:amount_invalid, :unprocessable_entity)
      rescue Commerce::CommissionPayoutDispatch::AmountExceedsOutstanding
        render_error(:amount_exceeds_outstanding, :unprocessable_entity)
      rescue Commerce::CommissionPayoutDispatch::PaymentMethodUnsupported
        render_error(:payment_method_unsupported, :unprocessable_entity)
      end

      private

      def set_provider
        @provider = Provider::Profile.find(params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      def payout_params
        params.permit(:amount_cents, payment: [:method])
      end

      def payout_detail(invoice)
        payment = invoice.payments.completed.first
        {
          receipt: invoice.receipt_number,
          hashid: invoice.hashid,
          date: invoice.created_at.iso8601,
          amount: money(invoice.total),
          method: payment&.method,
          status: invoice.status,
          provider: {code: @provider.code, name: @provider.name},
          settled: invoice.commission_payouts.map { |cp| settled_row(cp) }
        }
      end

      def settled_row(commission_payout)
        commission = commission_payout.commission
        full       = commission_payout.amount == commission.total_payout_amount
        {
          commission_code: commission.code,
          date: commission.created_at.to_date.iso8601,
          earned: money(commission.total_payout_amount),
          allocated: money(commission_payout.amount),
          coverage: full ? "full" : "partial"
        }
      end

      def money(value)
        value.to_hash.transform_keys(&:to_s)
      end
    end
  end
end
```

> `Commerce::Commission` includes `CodeHashids`, so `commission.code` exists. `Money#to_hash` yields `{ cents:, currency_iso: }`.

- [ ] **Step 5: Run the request spec to verify create passes**

Run: `with-rvm bundle exec rspec spec/requests/api/providers/payouts_spec.rb`
Expected: PASS (the create + 404 examples; index/show specs are added in Tasks 3–4).

- [ ] **Step 6: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/providers/payouts_controller.rb spec/requests/api/providers/payouts_spec.rb config/routes/api.rb
git add config/routes/api.rb app/controllers/api/providers/payouts_controller.rb spec/requests/api/providers/payouts_spec.rb
git commit -m "✨ Add provider payouts create endpoint"
```

---

## Task 3: `PayoutsController#index` (summary + history)

**Files:**
- Modify: `app/controllers/api/providers/payouts_controller.rb`
- Test: `spec/requests/api/providers/payouts_spec.rb`

**Interfaces:**
- Produces: `GET /api/providers/:provider_id/payouts` → `{ summary: { total_earned, paid_out, outstanding (MoneyValue), commissions_count, payouts_count, unpaid_count, oldest_unpaid_date }, unpaid_commissions: [{ code, date, remaining }], payouts: [{ receipt, hashid, date, amount, settled_count, status }] }`. `payouts` is newest-first; supports `?before=<iso8601>` and `?per_page=` (1..50, default 10).

- [ ] **Step 1: Add failing index examples**

Add inside the existing `RSpec.describe "API::Providers::PayoutsController" ...` block in `spec/requests/api/providers/payouts_spec.rb`:

```ruby
  describe "GET /api/providers/:provider_id/payouts" do
    it "returns the summary, unpaid commissions, and payout history" do
      earn!(500_00, created_at: 2.days.ago)
      earn!(300_00)
      Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(500_00, "PHP")).call

      get "/api/providers/#{provider.id}/payouts"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body

      expect(body["summary"]).to include(
        "total_earned", "paid_out", "outstanding",
        "commissions_count", "payouts_count", "unpaid_count", "oldest_unpaid_date"
      )
      expect(body["summary"]["paid_out"]).to eq({"cents" => 500_00, "currency_iso" => "PHP"})
      expect(body["summary"]["outstanding"]).to eq({"cents" => 300_00, "currency_iso" => "PHP"})
      expect(body["summary"]["payouts_count"]).to eq(1)

      expect(body["unpaid_commissions"]).to be_an(Array)
      expect(body["unpaid_commissions"].first).to include("code", "date", "remaining")

      expect(body["payouts"].size).to eq(1)
      expect(body["payouts"].first).to include("receipt", "hashid", "date", "amount", "settled_count", "status")
      expect(body["payouts"].first["settled_count"]).to eq(1)
    end

    it "returns empty data for a provider with no commissions" do
      get "/api/providers/#{provider.id}/payouts"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["summary"]["outstanding"]).to eq({"cents" => 0, "currency_iso" => "PHP"})
      expect(body["payouts"]).to eq([])
      expect(body["unpaid_commissions"]).to eq([])
    end
  end
```

- [ ] **Step 2: Run to verify the index examples fail**

Run: `with-rvm bundle exec rspec spec/requests/api/providers/payouts_spec.rb -e "GET /api/providers/:provider_id/payouts"`
Expected: FAIL — `The action 'index' could not be found` (AbstractController error).

- [ ] **Step 3: Implement `index` + summary helpers**

In `app/controllers/api/providers/payouts_controller.rb`, add the `index` action above `create` (after `before_action`):

```ruby
      def index
        render json: {
          summary: summary,
          unpaid_commissions: unpaid_commissions.map { |c| unpaid_row(c) },
          payouts: payout_invoices.map { |invoice| payout_row(invoice) }
        }
      end
```

Add these private methods (below the existing private helpers):

```ruby
      def summary
        earned    = unpaid_commissions_all.sum(zero) { |c| c.total_payout_amount }
        paid_out  = payout_invoices_all.sum(zero) { |invoice| invoice.total }
        unpaid    = unpaid_commissions
        {
          total_earned: money(earned),
          paid_out: money(paid_out),
          outstanding: money(earned - paid_out),
          commissions_count: unpaid_commissions_all.size,
          payouts_count: payout_invoices_all.size,
          unpaid_count: unpaid.size,
          oldest_unpaid_date: unpaid.first&.created_at&.to_date&.iso8601
        }
      end

      def unpaid_row(commission)
        {
          code: commission.code,
          date: commission.created_at.to_date.iso8601,
          remaining: money(commission.remaining_amount)
        }
      end

      def payout_row(invoice)
        {
          receipt: invoice.receipt_number,
          hashid: invoice.hashid,
          date: invoice.created_at.iso8601,
          amount: money(invoice.total),
          settled_count: invoice.commission_payouts.size,
          status: invoice.status
        }
      end

      # All non-cancelled debit commissions for this provider (for earned/counts).
      def unpaid_commissions_all
        @unpaid_commissions_all ||= Commerce::Commission.debit
          .where(recipient: @provider).where.not(status: :cancelled)
          .order(created_at: :asc).to_a
      end

      # Subset still owing money — drives the allocation preview and oldest-unpaid date.
      def unpaid_commissions
        @unpaid_commissions ||= unpaid_commissions_all.select { |c| c.remaining_amount.positive? }
      end

      def payout_invoices_all
        @payout_invoices_all ||= Commerce::Invoice.outbound
          .where(recipient: @provider).order(created_at: :desc).to_a
      end

      def payout_invoices
        scope    = Commerce::Invoice.outbound.where(recipient: @provider).order(created_at: :desc)
        per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, 50) : 10
        scope    = scope.where(created_at: ...cursor) if cursor
        scope.limit(per_page).to_a
      end

      def cursor
        return if params[:before].blank?

        Time.zone.parse(params[:before])
      rescue ArgumentError
        nil
      end

      def zero
        Money.new(0, "PHP")
      end
```

- [ ] **Step 4: Run the request spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/requests/api/providers/payouts_spec.rb`
Expected: PASS (create + index examples).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/providers/payouts_controller.rb spec/requests/api/providers/payouts_spec.rb
git add app/controllers/api/providers/payouts_controller.rb spec/requests/api/providers/payouts_spec.rb
git commit -m "✨ Add provider payouts index (summary + history)"
```

---

## Task 4: `PayoutsController#show` (dedicated payout detail)

**Files:**
- Modify: `app/controllers/api/providers/payouts_controller.rb`
- Test: `spec/requests/api/providers/payouts_spec.rb`

**Interfaces:**
- Produces: `GET /api/providers/:provider_id/payouts/:id` (`:id` = invoice hashid) → the same `payout_detail` shape returned by `create`, scoped to the provider; 404 if the payout belongs to a different provider or is not found.

- [ ] **Step 1: Add failing show examples**

Add inside the existing describe block in `spec/requests/api/providers/payouts_spec.rb`:

```ruby
  describe "GET /api/providers/:provider_id/payouts/:id" do
    it "returns the payout with its settled commissions" do
      earn!(500_00, created_at: 2.days.ago)
      earn!(500_00)
      invoice = Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(700_00, "PHP")).call

      get "/api/providers/#{provider.id}/payouts/#{invoice.hashid}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body["receipt"]).to eq(invoice.receipt_number)
      expect(body["amount"]).to eq({"cents" => 700_00, "currency_iso" => "PHP"})
      expect(body["settled"].size).to eq(2)
      coverages = body["settled"].map { |s| s["coverage"] }
      expect(coverages).to contain_exactly("full", "partial")
    end

    it "returns 404 for a payout belonging to another provider" do
      other = create(:provider_profile, :without_default_working_hours, name: "Other Person")
      earn!(300_00)
      invoice = Commerce::CommissionPayoutDispatch.new(provider: provider, amount: Money.new(300_00, "PHP")).call

      get "/api/providers/#{other.id}/payouts/#{invoice.hashid}"

      expect(response).to have_http_status(:not_found)
    end
  end
```

- [ ] **Step 2: Run to verify the show examples fail**

Run: `with-rvm bundle exec rspec spec/requests/api/providers/payouts_spec.rb -e "GET /api/providers/:provider_id/payouts/:id"`
Expected: FAIL — `The action 'show' could not be found`.

- [ ] **Step 3: Implement `show`**

In `app/controllers/api/providers/payouts_controller.rb`, add the `show` action after `create`, plus the `payout_for_provider?` guard in the private section:

```ruby
      def show
        invoice = Commerce::Invoice.find_by_hashid(params[:id], skip_invalid: true)
        return render_error(:payout_not_found, :not_found) unless payout_for_provider?(invoice)

        render json: payout_detail(invoice)
      rescue ActiveRecord::RecordNotFound
        render_error(:payout_not_found, :not_found)
      end
```

```ruby
      def payout_for_provider?(invoice)
        invoice.present? && invoice.outbound? && invoice.recipient == @provider
      end
```

> `find_by_hashid` is a class singleton method that calls `find` unscoped, so we fetch by hashid and then assert the record is an outbound payout for *this* provider — this is more robust than relying on relation-scoping delegation. `skip_invalid: true` turns a malformed hashid into `nil` (→ 404) instead of a `Hashids::InputError` (500); `find` still raises `RecordNotFound` for a well-formed hashid whose id no longer exists, caught by the rescue.

- [ ] **Step 4: Run the full request spec to verify it passes**

Run: `with-rvm bundle exec rspec spec/requests/api/providers/payouts_spec.rb`
Expected: PASS (all examples).

- [ ] **Step 5: Rubocop + commit**

```bash
with-rvm bundle exec rubocop app/controllers/api/providers/payouts_controller.rb spec/requests/api/providers/payouts_spec.rb
git add app/controllers/api/providers/payouts_controller.rb spec/requests/api/providers/payouts_spec.rb
git commit -m "✨ Add provider payout detail endpoint"
```

---

## Task 5: React Query hooks + types

**Files:**
- Create: `app/frontend/features/Provider/Payouts/useProviderPayouts.ts`
- Create: `app/frontend/features/Provider/Payouts/usePayoutDetail.ts`
- Create: `app/frontend/features/Provider/Payouts/useCreatePayout.ts`
- Test: `app/frontend/features/Provider/Payouts/__tests__/useCreatePayout.test.ts`

**Interfaces:**
- Consumes: `apiFetch` from `@/lib/apiFetch`; `MoneyValue` from `@/features/Provider/Earnings/useProviderEarnings`.
- Produces:
  - `useProviderPayouts(id) → UseQueryResult<ProviderPayouts>`.
  - `usePayoutDetail(id, receipt) → UseQueryResult<PayoutDetail>`.
  - `useCreatePayout(id) → UseMutationResult` whose `mutate({ amount_cents, method })` POSTs and invalidates `["provider", id, "payouts"]` + `["provider", id, "earnings"]`.
  - Types: `ProviderPayouts`, `PayoutSummary`, `UnpaidCommission`, `PayoutRow`, `PayoutDetail`, `SettledCommission`.

- [ ] **Step 1: Create `useProviderPayouts.ts` (types + index hook)**

Create `app/frontend/features/Provider/Payouts/useProviderPayouts.ts`:

```ts
import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";
import type { MoneyValue } from "@/features/Provider/Earnings/useProviderEarnings";

export type { MoneyValue };

export type PayoutSummary = {
  total_earned: MoneyValue;
  paid_out: MoneyValue;
  outstanding: MoneyValue;
  commissions_count: number;
  payouts_count: number;
  unpaid_count: number;
  oldest_unpaid_date: string | null;
};

export type UnpaidCommission = { code: string; date: string; remaining: MoneyValue };

export type PayoutRow = {
  receipt: string;
  hashid: string;
  date: string;
  amount: MoneyValue;
  settled_count: number;
  status: string;
};

export type ProviderPayouts = {
  summary: PayoutSummary;
  unpaid_commissions: UnpaidCommission[];
  payouts: PayoutRow[];
};

export function useProviderPayouts(id: number | string) {
  return useQuery<ProviderPayouts>({
    queryKey: ["provider", id, "payouts"],
    queryFn: () => apiFetch(`/api/providers/${id}/payouts`),
    enabled: Boolean(id),
  });
}
```

- [ ] **Step 2: Create `usePayoutDetail.ts`**

Create `app/frontend/features/Provider/Payouts/usePayoutDetail.ts`:

```ts
import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";
import type { MoneyValue } from "./useProviderPayouts";

export type SettledCommission = {
  commission_code: string;
  date: string;
  earned: MoneyValue;
  allocated: MoneyValue;
  coverage: "full" | "partial";
};

export type PayoutDetail = {
  receipt: string;
  hashid: string;
  date: string;
  amount: MoneyValue;
  method: string | null;
  status: string;
  provider: { code: string; name: string };
  settled: SettledCommission[];
};

export function usePayoutDetail(id: number | string, receipt: string) {
  return useQuery<PayoutDetail>({
    queryKey: ["provider", id, "payout", receipt],
    queryFn: () => apiFetch(`/api/providers/${id}/payouts/${receipt}`),
    enabled: Boolean(id) && Boolean(receipt),
  });
}
```

- [ ] **Step 3: Create `useCreatePayout.ts`**

Create `app/frontend/features/Provider/Payouts/useCreatePayout.ts`:

```ts
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CreatePayoutInput = { amount_cents: number; method: string };

export function useCreatePayout(id: number | string) {
  const queryClient = useQueryClient();

  return useMutation({
    mutationFn: ({ amount_cents, method }: CreatePayoutInput) =>
      apiFetch(`/api/providers/${id}/payouts`, {
        method: "POST",
        body: JSON.stringify({ amount_cents, payment: { method } }),
      }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["provider", id, "payouts"] });
      queryClient.invalidateQueries({ queryKey: ["provider", id, "earnings"] });
    },
  });
}
```

- [ ] **Step 4: Write the hook test**

Create `app/frontend/features/Provider/Payouts/__tests__/useCreatePayout.test.ts`:

```ts
import { renderHook } from "@testing-library/react";
import { useCreatePayout } from "@/features/Provider/Payouts/useCreatePayout";

jest.mock("@tanstack/react-query", () => ({
  ...jest.requireActual("@tanstack/react-query"),
  useMutation: jest.fn(),
  useQueryClient: jest.fn(() => ({ invalidateQueries: jest.fn() })),
}));

jest.mock("@/lib/apiFetch", () => ({ apiFetch: jest.fn().mockResolvedValue({}) }));

const { useMutation } = require("@tanstack/react-query");
const { apiFetch } = require("@/lib/apiFetch");

describe("useCreatePayout", () => {
  let mutationFn: (input: { amount_cents: number; method: string }) => Promise<unknown>;

  beforeEach(() => {
    jest.clearAllMocks();
    useMutation.mockImplementation(({ mutationFn: fn }: any) => {
      mutationFn = fn;
      return { mutate: jest.fn(), isPending: false };
    });
  });

  it("POSTs amount and payment method to the provider payouts endpoint", async () => {
    renderHook(() => useCreatePayout(7));
    await mutationFn({ amount_cents: 70000, method: "cash" });

    expect(apiFetch).toHaveBeenCalledWith("/api/providers/7/payouts", {
      method: "POST",
      body: JSON.stringify({ amount_cents: 70000, payment: { method: "cash" } }),
    });
  });
});
```

- [ ] **Step 5: Run the hook test to verify it passes**

Run: `yarn jest app/frontend/features/Provider/Payouts/__tests__/useCreatePayout.test.ts`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Provider/Payouts/useProviderPayouts.ts app/frontend/features/Provider/Payouts/usePayoutDetail.ts app/frontend/features/Provider/Payouts/useCreatePayout.ts app/frontend/features/Provider/Payouts/__tests__/useCreatePayout.test.ts
git commit -m "✨ Add provider payouts React Query hooks"
```

---

## Task 6: Payouts page — summary cards + history + route

**Files:**
- Create: `app/frontend/features/Provider/Payouts/ProviderPayoutsSummary.tsx`
- Create: `app/frontend/features/Provider/Payouts/ProviderPayoutsHistory.tsx`
- Create: `app/frontend/pages/ProviderPayoutsPage.tsx`
- Modify: `app/frontend/App.tsx`
- Test: `app/frontend/features/Provider/Payouts/__tests__/ProviderPayoutsSummary.test.tsx`

**Interfaces:**
- Consumes: `ProviderPayouts`, `PayoutSummary`, `PayoutRow` (Task 5); `useProviderPayouts` (Task 5); `formatMoney` from `@/features/Chat/moneyUtils`; Catalyst `Table`, `Badge`, `Heading`, `Button`.
- Produces:
  - `ProviderPayoutsSummary({ summary, isLoading })` — three cards.
  - `ProviderPayoutsHistory({ id, payouts, isLoading })` — Catalyst table; rows link to `/providers/:id/payouts/:hashid`.
  - `ProviderPayoutsPage` at route `/providers/:id/payouts`.

- [ ] **Step 1: Create `ProviderPayoutsSummary.tsx`**

Create `app/frontend/features/Provider/Payouts/ProviderPayoutsSummary.tsx`:

```tsx
import { formatMoney } from "@/features/Chat/moneyUtils";
import type { PayoutSummary } from "./useProviderPayouts";

function Card({ title, amount, caption, isLoading }: {
  title: string;
  amount: string;
  caption: string;
  isLoading: boolean;
}) {
  const borderClass = isLoading ? "animate-spin-border-success-shimmering" : "cc-input-pill";
  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>{title}</h3>
      <p className="text-2xl font-bold">{isLoading ? "—" : amount}</p>
      <p className="text-zinc-500 text-xs mt-1">{isLoading ? "—" : caption}</p>
    </div>
  );
}

type Props = { summary: PayoutSummary | undefined; isLoading: boolean };

export function ProviderPayoutsSummary({ summary, isLoading }: Props) {
  return (
    <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
      <Card
        title="Total earned"
        amount={summary ? formatMoney(summary.total_earned) : "—"}
        caption={`${summary?.commissions_count ?? 0} commissions`}
        isLoading={isLoading}
      />
      <Card
        title="Paid out"
        amount={summary ? formatMoney(summary.paid_out) : "—"}
        caption={`${summary?.payouts_count ?? 0} payouts`}
        isLoading={isLoading}
      />
      <Card
        title="Outstanding"
        amount={summary ? formatMoney(summary.outstanding) : "—"}
        caption={
          summary?.oldest_unpaid_date
            ? `${summary.unpaid_count} unpaid · oldest ${summary.oldest_unpaid_date}`
            : "Nothing outstanding"
        }
        isLoading={isLoading}
      />
    </div>
  );
}
```

- [ ] **Step 2: Create `ProviderPayoutsHistory.tsx`**

Create `app/frontend/features/Provider/Payouts/ProviderPayoutsHistory.tsx`:

```tsx
import { formatMoney } from "@/features/Chat/moneyUtils";
import { Badge } from "@/components/catalyst/badge";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/catalyst/table";
import type { PayoutRow } from "./useProviderPayouts";

const STATUS_COLOR: Record<string, "lime" | "amber" | "zinc"> = {
  paid: "lime",
  partially_paid: "amber",
};

type Props = { id: number | string; payouts: PayoutRow[]; isLoading: boolean };

export function ProviderPayoutsHistory({ id, payouts, isLoading }: Props) {
  if (isLoading) {
    return <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-32" />;
  }

  if (payouts.length === 0) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill text-sm text-zinc-500">No payouts yet.</div>
    );
  }

  return (
    <Table>
      <TableHead>
        <TableRow>
          <TableHeader>Date</TableHeader>
          <TableHeader>Receipt</TableHeader>
          <TableHeader>Amount</TableHeader>
          <TableHeader>Settled</TableHeader>
          <TableHeader>Status</TableHeader>
        </TableRow>
      </TableHead>
      <TableBody>
        {payouts.map((p) => (
          <TableRow key={p.hashid} href={`/providers/${id}/payouts/${p.hashid}`}>
            <TableCell>{p.date.slice(0, 10)}</TableCell>
            <TableCell className="font-mono">{p.receipt}</TableCell>
            <TableCell>{formatMoney(p.amount)}</TableCell>
            <TableCell>{p.settled_count} commissions</TableCell>
            <TableCell>
              <Badge color={STATUS_COLOR[p.status] ?? "zinc"}>{p.status.replace("_", " ")}</Badge>
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
```

- [ ] **Step 3: Create `ProviderPayoutsPage.tsx`**

Create `app/frontend/pages/ProviderPayoutsPage.tsx`:

```tsx
import { useState } from "react";
import { useParams } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { useProviderProfile } from "@/features/Provider/useProvider";
import { useProviderPayouts } from "@/features/Provider/Payouts/useProviderPayouts";
import { ProviderPayoutsSummary } from "@/features/Provider/Payouts/ProviderPayoutsSummary";
import { ProviderPayoutsHistory } from "@/features/Provider/Payouts/ProviderPayoutsHistory";
import { PayOutDialog } from "@/features/Provider/Payouts/PayOutDialog";

export function ProviderPayoutsPage() {
  const { id } = useParams<{ id: string }>();
  const [payOutOpen, setPayOutOpen] = useState(false);

  const { data: provider, isLoading: profileLoading } = useProviderProfile(id!);
  const { data, isLoading } = useProviderPayouts(id!);

  const outstanding = data?.summary.outstanding;
  const canPayOut = Boolean(outstanding && outstanding.cents > 0);

  return (
    <div className="mx-auto max-w-5xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <Button plain href={`/providers/${id}`}>‹ Back to dashboard</Button>
          {profileLoading ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <Heading>{provider?.name}</Heading>
          )}
          {provider?.code && (
            <p className="text-sm text-zinc-500 font-mono mt-0.5">{provider.code} · Commission payouts</p>
          )}
        </div>
        <Button disabled={!canPayOut} onClick={() => setPayOutOpen(true)}>Pay Out</Button>
      </div>

      <ProviderPayoutsSummary summary={data?.summary} isLoading={isLoading} />

      <div className="space-y-3">
        <h2 className="text-sm font-semibold" style={{ color: "var(--cc-text)" }}>Payout history</h2>
        <ProviderPayoutsHistory id={id!} payouts={data?.payouts ?? []} isLoading={isLoading} />
      </div>

      <PayOutDialog
        id={id!}
        open={payOutOpen}
        onClose={() => setPayOutOpen(false)}
        outstanding={outstanding}
        unpaidCommissions={data?.unpaid_commissions ?? []}
      />
    </div>
  );
}
```

> `useProviderProfile` already exists in `@/features/Provider/useProvider` (used by `ProviderDashboardPage`). `PayOutDialog` is created in Task 7 — this page imports it now; the page test in this task does not exercise the dialog.

- [ ] **Step 4: Add the route**

In `app/frontend/App.tsx`, add the import near the other page imports:

```tsx
import { ProviderPayoutsPage } from "@/pages/ProviderPayoutsPage";
```

And add the route immediately after the `/providers/:id/working-hours` route:

```tsx
        <Route path="/providers/:id/payouts" element={<ProviderPayoutsPage />} />
```

- [ ] **Step 5: Write the summary test**

Create `app/frontend/features/Provider/Payouts/__tests__/ProviderPayoutsSummary.test.tsx`:

```tsx
import { render, screen } from "@testing-library/react";
import { ProviderPayoutsSummary } from "../ProviderPayoutsSummary";
import type { PayoutSummary } from "../useProviderPayouts";

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const SUMMARY: PayoutSummary = {
  total_earned: PHP(1245000),
  paid_out: PHP(900000),
  outstanding: PHP(345000),
  commissions_count: 142,
  payouts_count: 8,
  unpaid_count: 23,
  oldest_unpaid_date: "2026-06-02",
};

describe("ProviderPayoutsSummary", () => {
  it("renders the three money figures", () => {
    render(<ProviderPayoutsSummary summary={SUMMARY} isLoading={false} />);

    expect(screen.getByText("₱12,450.00")).toBeInTheDocument();
    expect(screen.getByText("₱9,000.00")).toBeInTheDocument();
    expect(screen.getByText("₱3,450.00")).toBeInTheDocument();
  });

  it("shows the oldest unpaid caption", () => {
    render(<ProviderPayoutsSummary summary={SUMMARY} isLoading={false} />);
    expect(screen.getByText("23 unpaid · oldest 2026-06-02")).toBeInTheDocument();
  });

  it("shows loading placeholders", () => {
    render(<ProviderPayoutsSummary summary={undefined} isLoading={true} />);
    expect(screen.getAllByText("—").length).toBeGreaterThan(0);
  });
});
```

- [ ] **Step 6: Run the test to verify it passes**

Run: `yarn jest app/frontend/features/Provider/Payouts/__tests__/ProviderPayoutsSummary.test.tsx`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add app/frontend/features/Provider/Payouts/ProviderPayoutsSummary.tsx app/frontend/features/Provider/Payouts/ProviderPayoutsHistory.tsx app/frontend/pages/ProviderPayoutsPage.tsx app/frontend/App.tsx app/frontend/features/Provider/Payouts/__tests__/ProviderPayoutsSummary.test.tsx
git commit -m "✨ Add provider payouts page with summary and history"
```

---

## Task 7: Pay Out modal

**Files:**
- Create: `app/frontend/features/Provider/Payouts/PayOutDialog.tsx`
- Test: `app/frontend/features/Provider/Payouts/__tests__/PayOutDialog.test.tsx`

**Interfaces:**
- Consumes: `useCreatePayout` (Task 5); `MoneyValue`, `UnpaidCommission` (Task 5); `formatMoney`; Catalyst `Dialog`, `DialogTitle`, `DialogBody`, `DialogActions`, `Button`, `Input`, `Select`.
- Produces: `PayOutDialog({ id, open, onClose, outstanding, unpaidCommissions })`. Amount is capped at `outstanding`. Confirm calls the mutation with `{ amount_cents, method: "cash" }` and closes on success. Shows a live oldest-first allocation preview computed from `unpaidCommissions`.

- [ ] **Step 1: Create `PayOutDialog.tsx`**

Create `app/frontend/features/Provider/Payouts/PayOutDialog.tsx`:

```tsx
import { useMemo, useState } from "react";
import { Dialog, DialogTitle, DialogBody, DialogActions } from "@/components/catalyst/dialog";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import { formatMoney } from "@/features/Chat/moneyUtils";
import { useCreatePayout } from "./useCreatePayout";
import type { MoneyValue, UnpaidCommission } from "./useProviderPayouts";

type Props = {
  id: number | string;
  open: boolean;
  onClose: () => void;
  outstanding: MoneyValue | undefined;
  unpaidCommissions: UnpaidCommission[];
};

// Walks unpaid commissions oldest-first, mirroring the server allocation, for preview only.
function previewAllocation(unpaid: UnpaidCommission[], amountCents: number) {
  let left = amountCents;
  const rows: { code: string; date: string; cents: number; coverage: "full" | "partial" }[] = [];
  for (const c of unpaid) {
    if (left <= 0) break;
    const portion = Math.min(c.remaining.cents, left);
    rows.push({
      code: c.code,
      date: c.date,
      cents: portion,
      coverage: portion === c.remaining.cents ? "full" : "partial",
    });
    left -= portion;
  }
  return rows;
}

export function PayOutDialog({ id, open, onClose, outstanding, unpaidCommissions }: Props) {
  const maxCents = outstanding?.cents ?? 0;
  const [amount, setAmount] = useState("");
  const { mutate, isPending } = useCreatePayout(id);

  const amountCents = Math.round(parseFloat(amount || "0") * 100);
  const valid = amountCents > 0 && amountCents <= maxCents;
  const preview = useMemo(
    () => (valid ? previewAllocation(unpaidCommissions, amountCents) : []),
    [valid, unpaidCommissions, amountCents],
  );

  const currency = outstanding?.currency_iso ?? "PHP";

  function confirm() {
    mutate({ amount_cents: amountCents, method: "cash" }, {
      onSuccess: () => {
        setAmount("");
        onClose();
      },
    });
  }

  return (
    <Dialog open={open} onClose={onClose} size="md">
      <DialogTitle>Pay out commission</DialogTitle>
      <DialogBody className="space-y-4">
        <div className="flex justify-between text-sm">
          <span className="text-zinc-500">Outstanding</span>
          <span className="font-semibold">{outstanding ? formatMoney(outstanding) : "—"}</span>
        </div>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="payout-amount">Amount to pay</label>
          <Input
            id="payout-amount"
            type="number"
            min="0"
            step="0.01"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
          />
          <Button plain onClick={() => setAmount((maxCents / 100).toFixed(2))}>
            Pay full outstanding
          </Button>
        </div>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="payout-method">Payment method</label>
          <Select id="payout-method" defaultValue="cash">
            <option value="cash">Cash</option>
            <option value="transfer" disabled>Transfer (coming soon)</option>
          </Select>
        </div>

        {preview.length > 0 && (
          <div className="text-sm space-y-1">
            <p className="text-zinc-500">Allocated oldest-first:</p>
            <ul className="space-y-0.5">
              {preview.map((row) => (
                <li key={row.code} className="flex justify-between">
                  <span className="font-mono">{row.code} · {row.date}</span>
                  <span>
                    {formatMoney({ cents: row.cents, currency_iso: currency })} · {row.coverage}
                  </span>
                </li>
              ))}
            </ul>
          </div>
        )}
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onClose}>Cancel</Button>
        <Button disabled={!valid || isPending} onClick={confirm}>Confirm</Button>
      </DialogActions>
    </Dialog>
  );
}
```

- [ ] **Step 2: Write the modal test**

Create `app/frontend/features/Provider/Payouts/__tests__/PayOutDialog.test.tsx`:

```tsx
import { render, screen, fireEvent } from "@testing-library/react";
import { PayOutDialog } from "../PayOutDialog";

const mutate = jest.fn();
jest.mock("@/features/Provider/Payouts/useCreatePayout", () => ({
  useCreatePayout: () => ({ mutate, isPending: false }),
}));

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const UNPAID = [
  { code: "C-901", date: "2026-06-02", remaining: PHP(50000) },
  { code: "C-905", date: "2026-06-03", remaining: PHP(50000) },
];

function setup(props = {}) {
  return render(
    <PayOutDialog
      id={7}
      open={true}
      onClose={jest.fn()}
      outstanding={PHP(100000)}
      unpaidCommissions={UNPAID}
      {...props}
    />,
  );
}

describe("PayOutDialog", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the outstanding amount", () => {
    setup();
    expect(screen.getByText("₱1,000.00")).toBeInTheDocument();
  });

  it("previews oldest-first allocation when an amount is entered", () => {
    setup();
    fireEvent.change(screen.getByLabelText("Amount to pay"), { target: { value: "700" } });

    expect(screen.getByText(/C-901 · 2026-06-02/)).toBeInTheDocument();
    expect(screen.getByText(/₱500.00 · full/)).toBeInTheDocument();
    expect(screen.getByText(/₱200.00 · partial/)).toBeInTheDocument();
  });

  it("disables Confirm when amount exceeds outstanding", () => {
    setup();
    fireEvent.change(screen.getByLabelText("Amount to pay"), { target: { value: "2000" } });
    expect(screen.getByText("Confirm")).toBeDisabled();
  });

  it("submits a cash payout for the entered amount", () => {
    setup();
    fireEvent.change(screen.getByLabelText("Amount to pay"), { target: { value: "700" } });
    fireEvent.click(screen.getByText("Confirm"));

    expect(mutate).toHaveBeenCalledWith(
      { amount_cents: 70000, method: "cash" },
      expect.objectContaining({ onSuccess: expect.any(Function) }),
    );
  });
});
```

- [ ] **Step 3: Run the modal test to verify it passes**

Run: `yarn jest app/frontend/features/Provider/Payouts/__tests__/PayOutDialog.test.tsx`
Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add app/frontend/features/Provider/Payouts/PayOutDialog.tsx app/frontend/features/Provider/Payouts/__tests__/PayOutDialog.test.tsx
git commit -m "✨ Add Pay Out modal with oldest-first allocation preview"
```

---

## Task 8: Payout detail page

**Files:**
- Create: `app/frontend/features/Provider/Payouts/PayoutDetail.tsx`
- Create: `app/frontend/pages/ProviderPayoutDetailPage.tsx`
- Modify: `app/frontend/App.tsx`
- Test: `app/frontend/features/Provider/Payouts/__tests__/PayoutDetail.test.tsx`

**Interfaces:**
- Consumes: `usePayoutDetail` (Task 5); `PayoutDetail`, `SettledCommission` (Task 5); `formatMoney`; Catalyst `Table`, `Badge`, `DescriptionList`, `DescriptionTerm`, `DescriptionDetails`, `Heading`, `Button`.
- Produces: `PayoutDetail({ detail })` (presentational) + `ProviderPayoutDetailPage` at `/providers/:id/payouts/:receipt`.

- [ ] **Step 1: Create `PayoutDetail.tsx`**

Create `app/frontend/features/Provider/Payouts/PayoutDetail.tsx`:

```tsx
import { formatMoney } from "@/features/Chat/moneyUtils";
import { Badge } from "@/components/catalyst/badge";
import { DescriptionList, DescriptionTerm, DescriptionDetails } from "@/components/catalyst/description-list";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/catalyst/table";
import type { PayoutDetail as PayoutDetailData } from "./usePayoutDetail";

export function PayoutDetail({ detail }: { detail: PayoutDetailData }) {
  return (
    <div className="space-y-6">
      <DescriptionList>
        <DescriptionTerm>Amount</DescriptionTerm>
        <DescriptionDetails>{formatMoney(detail.amount)}</DescriptionDetails>
        <DescriptionTerm>Method</DescriptionTerm>
        <DescriptionDetails className="capitalize">{detail.method ?? "—"}</DescriptionDetails>
        <DescriptionTerm>Settled</DescriptionTerm>
        <DescriptionDetails>{detail.settled.length} commissions</DescriptionDetails>
      </DescriptionList>

      <div className="space-y-3">
        <h2 className="text-sm font-semibold" style={{ color: "var(--cc-text)" }}>Settled commissions</h2>
        <Table>
          <TableHead>
            <TableRow>
              <TableHeader>Commission</TableHeader>
              <TableHeader>Earned</TableHeader>
              <TableHeader>Allocated</TableHeader>
              <TableHeader>Coverage</TableHeader>
            </TableRow>
          </TableHead>
          <TableBody>
            {detail.settled.map((s) => (
              <TableRow key={s.commission_code}>
                <TableCell className="font-mono">{s.commission_code} · {s.date}</TableCell>
                <TableCell>{formatMoney(s.earned)}</TableCell>
                <TableCell>{formatMoney(s.allocated)}</TableCell>
                <TableCell>
                  <Badge color={s.coverage === "full" ? "lime" : "amber"}>{s.coverage}</Badge>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>
    </div>
  );
}
```

- [ ] **Step 2: Create `ProviderPayoutDetailPage.tsx`**

Create `app/frontend/pages/ProviderPayoutDetailPage.tsx`:

```tsx
import { useParams } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { Badge } from "@/components/catalyst/badge";
import { usePayoutDetail } from "@/features/Provider/Payouts/usePayoutDetail";
import { PayoutDetail } from "@/features/Provider/Payouts/PayoutDetail";

export function ProviderPayoutDetailPage() {
  const { id, receipt } = useParams<{ id: string; receipt: string }>();
  const { data, isLoading } = usePayoutDetail(id!, receipt!);

  return (
    <div className="mx-auto max-w-3xl px-4 py-8 space-y-6">
      <Button plain href={`/providers/${id}/payouts`}>‹ Back to payouts</Button>

      {isLoading || !data ? (
        <div className="h-6 w-48 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse" />
      ) : (
        <>
          <div className="flex items-center justify-between gap-4">
            <div>
              <Heading>Payout {data.receipt}</Heading>
              <p className="text-sm text-zinc-500 mt-0.5">
                {data.provider.name} · {data.provider.code} · {data.date.slice(0, 10)}
              </p>
            </div>
            <Badge color={data.status === "paid" ? "lime" : "amber"}>{data.status.replace("_", " ")}</Badge>
          </div>
          <PayoutDetail detail={data} />
        </>
      )}
    </div>
  );
}
```

- [ ] **Step 3: Add the route**

In `app/frontend/App.tsx`, add the import:

```tsx
import { ProviderPayoutDetailPage } from "@/pages/ProviderPayoutDetailPage";
```

And add the route immediately after the `/providers/:id/payouts` route:

```tsx
        <Route path="/providers/:id/payouts/:receipt" element={<ProviderPayoutDetailPage />} />
```

- [ ] **Step 4: Write the detail test**

Create `app/frontend/features/Provider/Payouts/__tests__/PayoutDetail.test.tsx`:

```tsx
import { render, screen } from "@testing-library/react";
import { PayoutDetail } from "../PayoutDetail";
import type { PayoutDetail as PayoutDetailData } from "../usePayoutDetail";

const PHP = (cents: number) => ({ cents, currency_iso: "PHP" });

const DETAIL: PayoutDetailData = {
  receipt: "INV-2026-0142",
  hashid: "Iabc",
  date: "2026-06-24T03:00:00Z",
  amount: PHP(150000),
  method: "cash",
  status: "paid",
  provider: { code: "P-ABC", name: "Jane Doe" },
  settled: [
    { commission_code: "C-901", date: "2026-06-02", earned: PHP(50000), allocated: PHP(50000), coverage: "full" },
    { commission_code: "C-912", date: "2026-06-04", earned: PHP(50000), allocated: PHP(45000), coverage: "partial" },
  ],
};

describe("PayoutDetail", () => {
  it("renders the amount and method", () => {
    render(<PayoutDetail detail={DETAIL} />);
    expect(screen.getByText("₱1,500.00")).toBeInTheDocument();
    expect(screen.getByText("cash")).toBeInTheDocument();
  });

  it("lists each settled commission with its coverage", () => {
    render(<PayoutDetail detail={DETAIL} />);
    expect(screen.getByText(/C-901 · 2026-06-02/)).toBeInTheDocument();
    expect(screen.getByText("full")).toBeInTheDocument();
    expect(screen.getByText("partial")).toBeInTheDocument();
  });
});
```

- [ ] **Step 5: Run the detail test to verify it passes**

Run: `yarn jest app/frontend/features/Provider/Payouts/__tests__/PayoutDetail.test.tsx`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Provider/Payouts/PayoutDetail.tsx app/frontend/pages/ProviderPayoutDetailPage.tsx app/frontend/App.tsx app/frontend/features/Provider/Payouts/__tests__/PayoutDetail.test.tsx
git commit -m "✨ Add provider payout detail page"
```

---

## Task 9: Full-suite verification

- [ ] **Step 1: Run the backend specs**

Run:
```bash
with-rvm bundle exec rspec \
  spec/domains/commerce/services/commission_payout_dispatch_spec.rb \
  spec/requests/api/providers/payouts_spec.rb
```
Expected: all green. Fix any regressions before proceeding.

- [ ] **Step 2: Run the frontend tests**

Run: `yarn jest app/frontend/features/Provider/Payouts`
Expected: all green.

- [ ] **Step 3: Rubocop on changed Ruby files**

Run: `with-rvm bundle exec rubocop $(git diff --name-only master...HEAD | grep -E '\.rb$' | grep -v 'db/schema.rb')`
Expected: no offenses on lines authored by this work. Fix any and add a fixup commit.

- [ ] **Step 4: Update the graphify graph**

Run: `graphify update .`
Expected: graph refreshed for the new/modified Ruby files.

---

## Self-Review Notes (for the implementer)

- **`remaining_amount`/`total_payout_amount` include tips.** Outstanding, earned, and the allocation all flow through these, so a commission's tip is part of what gets paid out. This is intentional and matches the `CommissionPayout` over-allocation validation, which is the backstop if a preview ever drifts.
- **CommissionPayout settles eagerly.** `CommissionPayout#after_create` recalculates the commission's status the moment it's created — before the invoice payment. The subsequent cash payment → `Invoice#on_paid` → `settle_commissions!` recalculation is idempotent, so the final state is correct either way.
- **The server owns allocation.** `PayOutDialog`'s `previewAllocation` is advisory; `Commerce::CommissionPayoutDispatch#allocate` is authoritative. Keep them in sync (both: oldest-first, `min(remaining, left)`), but never rely on the client value server-side.
- **Route ordering.** React Router v6 matches by specificity, so `/providers/:id/payouts` and `/providers/:id/payouts/:receipt` are not shadowed by `/providers/:id`. No ordering juggling needed.
- **`show` id is the invoice hashid**, displayed to users as the receipt number — these differ (`Iabc` vs `INV-2026-0142`). History rows already pass `hashid` in the link; don't switch to `receipt`.
