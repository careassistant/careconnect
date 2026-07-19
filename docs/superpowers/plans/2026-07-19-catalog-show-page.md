# Catalog Service/Product Show Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Admin/owner-facing show page for catalog services and products with details, sales stat tiles, and a provider (attendant) frequency bar chart filtered by a 7/30/90-day pill selector.

**Architecture:** A shared `Catalog::ItemReport` query object powers new `GET /api/catalog/{services,products}/:id/report` endpoints (admin-only via ActionPolicy). The frontend adds one `CatalogShowPage` handling both types (kind derived from URL, same pattern as `CatalogPage`), a recharts horizontal bar chart component, and report hooks in `useCatalog.ts`.

**Tech Stack:** Rails 8 + RSpec + FactoryBot (backend), React + TanStack Query + recharts + Jest/RTL (frontend).

**Spec:** `docs/superpowers/specs/2026-07-19-catalog-show-page-design.md`

## Global Constraints

- Ruby commands MUST be prefixed `with-rvm` (e.g. `rtk proxy with-rvm bin/rspec …`); all shell commands prefixed with `rtk`.
- Freeze constant values; prefer symbols over strings for hash defaults.
- Run rubocop on changed Ruby files at the end of each backend task: `rtk proxy with-rvm bin/rubocop <files>`.
- Commit steps require the user's explicit session permission per CLAUDE.md. If permission was not granted in the executing session, stage files with `git add` and report instead of committing.
- `days` whitelist is exactly `[7, 30, 90]`, default `30`. Only `completed` orders count, windowed on `completed_at`.
- Orders without an attendant bucket as `"Unassigned"`.

---

### Task 1: `Catalog::ItemReport` query object

**Files:**
- Create: `app/domains/catalog/services/item_report.rb`
- Test: `spec/domains/catalog/item_report_spec.rb`

**Interfaces:**
- Consumes: `Commerce::OrderItem` (`catalog_item` polymorphic, `amount_cents`), `Commerce::Order` (`status` enum with `completed`, `completed_at`, polymorphic `attendant`).
- Produces: `Catalog::ItemReport.new(item:, days:).call` → `{days: Integer, orders_count: Integer, revenue_cents: Integer, last_ordered_at: Time|nil, attendant_frequency: [{name: String, count: Integer}, …]}`. Used by Task 2 controllers.

**Note on test data:** `Commerce::OrderItem` validates `order_is_modifiable`, so line items cannot be created on already-completed orders. Create the order as draft, add the item, then `update_columns` to completed (this also skips the invoice-issuance callback, which we don't want firing in these tests).

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Catalog::ItemReport do
  let(:service) { create(:catalog_service, name: "Haircut") }
  let(:provider) { create(:provider_profile, name: "Maria Cruz") }

  def completed_order_with_item(item, attendant: nil, completed_at: Time.current, amount_cents: 50_000)
    order = create(:commerce_order, attendant:)
    create(
      :commerce_order_item,
      order:,
      kind: item.kind,
      description: item.name,
      catalog_item: item,
      unit_price: Money.new(amount_cents),
      unit_qty: 1
    )
    order.update_columns(status: "completed", completed_at:)
    order
  end

  it "counts distinct completed orders within the window" do
    completed_order_with_item(service, attendant: provider)
    completed_order_with_item(service, attendant: provider, completed_at: 5.days.ago)

    report = described_class.new(item: service, days: 7).call

    expect(report[:orders_count]).to eq(2)
  end

  it "counts an order once even with multiple line items of the same item" do
    order = create(:commerce_order, attendant: provider)
    2.times do |n|
      create(:commerce_order_item, order:, kind: :service, description: "Haircut #{n}",
        catalog_item: service, unit_price: Money.new(10_000), unit_qty: 1)
    end
    order.update_columns(status: "completed", completed_at: Time.current)

    report = described_class.new(item: service, days: 7).call

    expect(report[:orders_count]).to eq(1)
    expect(report[:revenue_cents]).to eq(20_000)
  end

  it "excludes orders completed outside the window" do
    completed_order_with_item(service, completed_at: 40.days.ago)

    report = described_class.new(item: service, days: 30).call

    expect(report[:orders_count]).to eq(0)
    expect(report[:last_ordered_at]).to be_nil
  end

  it "excludes non-completed orders" do
    order = create(:commerce_order, attendant: provider)
    create(:commerce_order_item, order:, kind: :service, description: "Haircut",
      catalog_item: service, unit_price: Money.new(10_000), unit_qty: 1)

    report = described_class.new(item: service, days: 30).call

    expect(report[:orders_count]).to eq(0)
  end

  it "sums revenue for this item's line items only" do
    other = create(:catalog_service, name: "Massage")
    completed_order_with_item(service, amount_cents: 30_000)
    completed_order_with_item(other, amount_cents: 99_000)

    report = described_class.new(item: service, days: 30).call

    expect(report[:revenue_cents]).to eq(30_000)
  end

  it "groups attendant frequency with Unassigned bucket, sorted by count desc" do
    2.times { completed_order_with_item(service, attendant: provider) }
    completed_order_with_item(service)

    report = described_class.new(item: service, days: 30).call

    expect(report[:attendant_frequency]).to eq(
      [
        {name: "Maria Cruz", count: 2},
        {name: "Unassigned", count: 1}
      ]
    )
  end

  it "reports the most recent completed_at as last_ordered_at" do
    completed_order_with_item(service, completed_at: 3.days.ago)
    completed_order_with_item(service, completed_at: 1.day.ago)

    report = described_class.new(item: service, days: 30).call

    expect(report[:last_ordered_at]).to be_within(1.minute).of(1.day.ago)
  end

  it "falls back to 30 days for invalid days values" do
    expect(described_class.new(item: service, days: 999).call[:days]).to eq(30)
    expect(described_class.new(item: service, days: nil).call[:days]).to eq(30)
    expect(described_class.new(item: service, days: "7").call[:days]).to eq(7)
  end

  it "works for products" do
    product = create(:catalog_product, name: "Shampoo")
    completed_order_with_item(product, attendant: provider, amount_cents: 5_000)

    report = described_class.new(item: product, days: 7).call

    expect(report[:orders_count]).to eq(1)
    expect(report[:revenue_cents]).to eq(5_000)
    expect(report[:attendant_frequency]).to eq([{name: "Maria Cruz", count: 1}])
  end
end
```

- [ ] **Step 2: Run spec to verify it fails**

Run: `rtk proxy with-rvm bin/rspec spec/domains/catalog/item_report_spec.rb`
Expected: FAIL — `uninitialized constant Catalog::ItemReport`

- [ ] **Step 3: Write the implementation**

```ruby
# frozen_string_literal: true

module Catalog
  class ItemReport
    ALLOWED_DAYS = [7, 30, 90].freeze
    DEFAULT_DAYS = 30

    def initialize(item:, days: DEFAULT_DAYS)
      @item = item
      @days = ALLOWED_DAYS.include?(days.to_i) ? days.to_i : DEFAULT_DAYS
    end

    def call
      items = order_items.to_a
      orders = items.map(&:order).uniq

      {
        days:,
        orders_count: orders.size,
        revenue_cents: items.sum(&:amount_cents),
        last_ordered_at: orders.map(&:completed_at).max,
        attendant_frequency: attendant_frequency(orders)
      }
    end

    private

    attr_reader :item, :days

    def order_items
      Commerce::OrderItem
        .where(catalog_item: item)
        .joins(:order)
        .merge(Commerce::Order.completed.where(completed_at: days.days.ago..))
        .includes(order: :attendant)
    end

    def attendant_frequency(orders)
      orders
        .group_by { |order| order.attendant&.name || "Unassigned" }
        .map { |name, grouped| {name:, count: grouped.size} }
        .sort_by { |entry| -entry[:count] }
    end
  end
end
```

- [ ] **Step 4: Run spec to verify it passes**

Run: `rtk proxy with-rvm bin/rspec spec/domains/catalog/item_report_spec.rb`
Expected: PASS (9 examples)

- [ ] **Step 5: Rubocop**

Run: `rtk proxy with-rvm bin/rubocop app/domains/catalog/services/item_report.rb spec/domains/catalog/item_report_spec.rb`
Expected: no offenses (fix any that appear)

- [ ] **Step 6: Commit**

```bash
rtk git add app/domains/catalog/services/item_report.rb spec/domains/catalog/item_report_spec.rb
rtk git commit -m "✨ Catalog::ItemReport query object for show-page reports"
```

---

### Task 2: Report endpoints (routes, policies, controller actions)

**Files:**
- Modify: `config/routes/api.rb:6-9`
- Modify: `app/policies/catalog/service_policy.rb`
- Modify: `app/policies/catalog/product_policy.rb`
- Modify: `app/controllers/api/catalog/services_controller.rb`
- Modify: `app/controllers/api/catalog/products_controller.rb`
- Test: `spec/requests/api/catalog/services_spec.rb`, `spec/requests/api/catalog/products_spec.rb`

**Interfaces:**
- Consumes: `Catalog::ItemReport.new(item:, days:).call` from Task 1.
- Produces: `GET /api/catalog/services/:id/report?days=N` and `GET /api/catalog/products/:id/report?days=N` returning the ItemReport hash as JSON (`last_ordered_at` serialized as ISO8601 string or null). Admin/owner only (403 otherwise). Used by Task 4 hooks.

- [ ] **Step 1: Write the failing request specs**

Append to `spec/requests/api/catalog/services_spec.rb` (inside the top-level `RSpec.describe` block, which already defines `account` and `admin` lets):

```ruby
  describe "GET /api/catalog/services/:id/report" do
    let!(:service) { create(:catalog_service, name: "Haircut") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        get "/api/catalog/services/#{service.id}/report"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "returns an empty report with default 30-day window" do
        get "/api/catalog/services/#{service.id}/report"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include(
          "days" => 30,
          "orders_count" => 0,
          "revenue_cents" => 0,
          "last_ordered_at" => nil,
          "attendant_frequency" => []
        )
      end

      it "honors a whitelisted days param" do
        get "/api/catalog/services/#{service.id}/report", params: {days: 7}
        expect(response.parsed_body["days"]).to eq(7)
      end

      it "falls back to 30 for non-whitelisted days" do
        get "/api/catalog/services/#{service.id}/report", params: {days: 999}
        expect(response.parsed_body["days"]).to eq(30)
      end

      it "includes attendant frequency from completed orders" do
        provider = create(:provider_profile, name: "Maria Cruz")
        order = create(:commerce_order, attendant: provider)
        create(:commerce_order_item, order:, kind: :service, description: "Haircut",
          catalog_item: service, unit_price: Money.new(35_000), unit_qty: 1)
        order.update_columns(status: "completed", completed_at: Time.current)

        get "/api/catalog/services/#{service.id}/report"

        expect(response.parsed_body["orders_count"]).to eq(1)
        expect(response.parsed_body["revenue_cents"]).to eq(35_000)
        expect(response.parsed_body["attendant_frequency"]).to eq(
          [{"name" => "Maria Cruz", "count" => 1}]
        )
      end

      it "returns 404 for unknown id" do
        get "/api/catalog/services/0/report"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
```

Append the product mirror to `spec/requests/api/catalog/products_spec.rb` (same location pattern; that spec file also defines `account` and `admin` lets — verify names before pasting and reuse whatever the file already calls them):

```ruby
  describe "GET /api/catalog/products/:id/report" do
    let!(:product) { create(:catalog_product, name: "Shampoo") }

    context "when authenticated as non-admin" do
      before { sign_in account }

      it "returns 403" do
        get "/api/catalog/products/#{product.id}/report"
        expect(response).to have_http_status(:forbidden)
      end
    end

    context "when authenticated as admin" do
      before { sign_in admin }

      it "returns an empty report with default 30-day window" do
        get "/api/catalog/products/#{product.id}/report"

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include(
          "days" => 30,
          "orders_count" => 0,
          "revenue_cents" => 0,
          "last_ordered_at" => nil,
          "attendant_frequency" => []
        )
      end

      it "includes attendant frequency from completed orders" do
        provider = create(:provider_profile, name: "Maria Cruz")
        order = create(:commerce_order, attendant: provider)
        create(:commerce_order_item, order:, kind: :product, description: "Shampoo",
          catalog_item: product, unit_price: Money.new(5_000), unit_qty: 1)
        order.update_columns(status: "completed", completed_at: Time.current)

        get "/api/catalog/products/#{product.id}/report"

        expect(response.parsed_body["orders_count"]).to eq(1)
        expect(response.parsed_body["attendant_frequency"]).to eq(
          [{"name" => "Maria Cruz", "count" => 1}]
        )
      end

      it "returns 404 for unknown id" do
        get "/api/catalog/products/0/report"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
```

- [ ] **Step 2: Run specs to verify they fail**

Run: `rtk proxy with-rvm bin/rspec spec/requests/api/catalog/`
Expected: new examples FAIL with routing errors (`No route matches`); pre-existing examples still PASS.

- [ ] **Step 3: Add routes**

In `config/routes/api.rb`, change the catalog namespace to:

```ruby
  namespace :catalog do
    resources :services, only: [:index, :show, :create, :update, :destroy] do
      member { get :report }
    end
    resources :products, only: [:index, :show, :create, :update, :destroy] do
      member { get :report }
    end
  end
```

- [ ] **Step 4: Add policy methods**

`app/policies/catalog/service_policy.rb`:

```ruby
# frozen_string_literal: true

class Catalog::ServicePolicy < ApplicationPolicy
  def index?   = true
  def show?    = true
  def create?  = admin?
  def update?  = admin?
  def destroy? = admin?
  def report?  = admin?
end
```

Apply the identical `def report? = admin?` line to `app/policies/catalog/product_policy.rb` (same structure).

- [ ] **Step 5: Add controller actions**

In `app/controllers/api/catalog/services_controller.rb`:
- Change the `before_action` line to include `:report`:

```ruby
      before_action :set_service, only: [:show, :update, :destroy, :report]
```

- Add the action after `destroy`:

```ruby
      def report
        authorize! @service, to: :report?
        render json: ::Catalog::ItemReport.new(item: @service, days: params[:days]).call
      end
```

In `app/controllers/api/catalog/products_controller.rb` do the same with its `set_product` before_action and `@product`:

```ruby
      before_action :set_product, only: [:show, :update, :destroy, :report]
```

```ruby
      def report
        authorize! @product, to: :report?
        render json: ::Catalog::ItemReport.new(item: @product, days: params[:days]).call
      end
```

(Read the products controller first — mirror its exact private method names.)

- [ ] **Step 6: Run specs to verify they pass**

Run: `rtk proxy with-rvm bin/rspec spec/requests/api/catalog/`
Expected: PASS (all examples, old and new)

- [ ] **Step 7: Rubocop**

Run: `rtk proxy with-rvm bin/rubocop config/routes/api.rb app/policies/catalog app/controllers/api/catalog spec/requests/api/catalog`
Expected: no offenses

- [ ] **Step 8: Commit**

```bash
rtk git add config/routes/api.rb app/policies/catalog app/controllers/api/catalog spec/requests/api/catalog
rtk git commit -m "✨ Admin-only catalog item report endpoints (7/30/90-day window)"
```

---

### Task 3: Add `max_commission_amount_cents` + timestamps to show payloads

**Files:**
- Modify: `app/controllers/api/catalog/services_controller.rb:55-66` (`service_payload`)
- Modify: `app/controllers/api/catalog/products_controller.rb` (its payload method)
- Test: `spec/requests/api/catalog/services_spec.rb`, `spec/requests/api/catalog/products_spec.rb`

**Interfaces:**
- Consumes: `Catalog::Service#max_commission_amount` / `Catalog::Product#max_commission_amount` (existing model methods returning `Money`).
- Produces: payloads gain `max_commission_amount_cents` (Integer), `created_at`, `updated_at` (ISO8601 strings). Used by Task 4 types and Task 6 page.

- [ ] **Step 1: Write the failing specs**

Add inside the existing `describe "GET /api/catalog/services/:id"` block in `spec/requests/api/catalog/services_spec.rb`:

```ruby
    it "includes max_commission_amount_cents and timestamps" do
      priced = create(:catalog_service, price: Money.new(100_000), max_commission_rate: 40)

      get "/api/catalog/services/#{priced.id}"

      expect(response.parsed_body["max_commission_amount_cents"]).to eq(40_000)
      expect(response.parsed_body["created_at"]).to be_present
      expect(response.parsed_body["updated_at"]).to be_present
    end
```

Add the equivalent inside the products show describe block in `spec/requests/api/catalog/products_spec.rb`:

```ruby
    it "includes max_commission_amount_cents and timestamps" do
      priced = create(:catalog_product, price: Money.new(50_000), max_commission_rate: 20)

      get "/api/catalog/products/#{priced.id}"

      expect(response.parsed_body["max_commission_amount_cents"]).to eq(10_000)
      expect(response.parsed_body["created_at"]).to be_present
      expect(response.parsed_body["updated_at"]).to be_present
    end
```

- [ ] **Step 2: Run specs to verify they fail**

Run: `rtk proxy with-rvm bin/rspec spec/requests/api/catalog/`
Expected: the two new examples FAIL (`max_commission_amount_cents` is nil)

- [ ] **Step 3: Extend the payloads**

In `service_payload` add three keys:

```ruby
      def service_payload(service)
        {
          id: service.id,
          code: service.code,
          name: service.name,
          description: service.description,
          price_cents: service.price_cents,
          status: service.status,
          commission_rate: service.commission_rate,
          max_commission_rate: service.max_commission_rate,
          max_commission_amount_cents: service.max_commission_amount.cents,
          created_at: service.created_at,
          updated_at: service.updated_at
        }
      end
```

Mirror in the products controller's payload method (keep its existing keys — including `sku` — and append the same three).

- [ ] **Step 4: Run specs to verify they pass**

Run: `rtk proxy with-rvm bin/rspec spec/requests/api/catalog/`
Expected: PASS

- [ ] **Step 5: Rubocop + commit**

```bash
rtk proxy with-rvm bin/rubocop app/controllers/api/catalog spec/requests/api/catalog
rtk git add app/controllers/api/catalog spec/requests/api/catalog
rtk git commit -m "✨ Expose max commission amount and timestamps in catalog payloads"
```

---

### Task 4: Frontend report types and hooks

**Files:**
- Modify: `app/frontend/features/Catalog/useCatalog.ts`

**Interfaces:**
- Consumes: Task 2 endpoints, Task 3 payload fields.
- Produces (used by Tasks 5–6):
  - `type ReportDays = 7 | 30 | 90`
  - `type CatalogReport = { days: number; orders_count: number; revenue_cents: number; last_ordered_at: string | null; attendant_frequency: { name: string; count: number }[] }`
  - `useCatalogServiceReport(id: number | string, days: ReportDays)` / `useCatalogProductReport(id: number | string, days: ReportDays)` — TanStack Query hooks, disabled when `id` is falsy (pass `""` to disable).
  - `CatalogService` / `CatalogProduct` types gain `max_commission_amount_cents: number; created_at: string; updated_at: string;`

- [ ] **Step 1: Extend types**

In `useCatalog.ts`, add to **both** `CatalogService` and `CatalogProduct` types (after `max_commission_rate: number;`):

```ts
  max_commission_amount_cents: number;
  created_at: string;
  updated_at: string;
```

Below the two item types, add:

```ts
export type ReportDays = 7 | 30 | 90;

export type CatalogReport = {
  days: number;
  orders_count: number;
  revenue_cents: number;
  last_ordered_at: string | null;
  attendant_frequency: { name: string; count: number }[];
};
```

- [ ] **Step 2: Add hooks**

After `useCatalogService`, add:

```ts
export function useCatalogServiceReport(id: number | string, days: ReportDays) {
  return useQuery<CatalogReport>({
    queryKey: ["catalog", "services", id, "report", days],
    queryFn: () => apiFetch(`/api/catalog/services/${id}/report?days=${days}`),
    enabled: Boolean(id),
  });
}
```

After `useCatalogProduct`, add:

```ts
export function useCatalogProductReport(id: number | string, days: ReportDays) {
  return useQuery<CatalogReport>({
    queryKey: ["catalog", "products", id, "report", days],
    queryFn: () => apiFetch(`/api/catalog/products/${id}/report?days=${days}`),
    enabled: Boolean(id),
  });
}
```

- [ ] **Step 3: Verify existing frontend tests still pass**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/`
Expected: PASS (types/hooks are additive)

- [ ] **Step 4: Commit**

```bash
rtk git add app/frontend/features/Catalog/useCatalog.ts
rtk git commit -m "✨ Catalog report types and query hooks"
```

---

### Task 5: `AttendantFrequencyChart` component

**Files:**
- Create: `app/frontend/features/Catalog/AttendantFrequencyChart.tsx`
- Test: `app/frontend/features/Catalog/__tests__/AttendantFrequencyChart.test.tsx`

**Interfaces:**
- Consumes: `CatalogReport` type from Task 4.
- Produces: `<AttendantFrequencyChart frequency={report?.attendant_frequency} isLoading={boolean} />` — horizontal recharts bar chart, loading shimmer, empty state "No orders for this period", title "Provider Frequency". Used by Task 6.

Follow the conventions in `app/frontend/features/Provider/Earnings/ProviderEarningsChart.tsx` (cc-input-pill card, shimmer loading, empty state). Note: jsdom gives ResponsiveContainer zero size, so tests assert on the card title / empty / loading states, not SVG internals (same approach as the existing chart tests — skim `app/frontend/features/Customer/Sessions/__tests__/CustomerSessionChart.test.tsx` first and match its style).

- [ ] **Step 1: Write the failing test**

```tsx
import { render, screen } from "@testing-library/react";
import { AttendantFrequencyChart } from "../AttendantFrequencyChart";

describe("AttendantFrequencyChart", () => {
  it("renders loading placeholder", () => {
    const { container } = render(
      <AttendantFrequencyChart frequency={undefined} isLoading />,
    );
    expect(
      container.querySelector(".animate-spin-border-success-shimmering"),
    ).toBeTruthy();
  });

  it("shows empty state when no data", () => {
    render(<AttendantFrequencyChart frequency={[]} isLoading={false} />);
    expect(screen.getByText("No orders for this period")).toBeInTheDocument();
  });

  it("renders the chart card when data present", () => {
    render(
      <AttendantFrequencyChart
        frequency={[
          { name: "Maria Cruz", count: 3 },
          { name: "Unassigned", count: 1 },
        ]}
        isLoading={false}
      />,
    );
    expect(screen.getByText("Provider Frequency")).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/AttendantFrequencyChart.test.tsx`
Expected: FAIL — cannot find module `../AttendantFrequencyChart`

- [ ] **Step 3: Write the component**

```tsx
import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
} from "recharts";
import type { CatalogReport } from "./useCatalog";

type Props = {
  frequency: CatalogReport["attendant_frequency"] | undefined;
  isLoading: boolean;
};

export function AttendantFrequencyChart({ frequency, isLoading }: Props) {
  if (isLoading) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-48" />
    );
  }

  if (!frequency || frequency.length === 0) {
    return (
      <div
        className="rounded-2xl px-4 py-6 cc-input-pill flex items-center justify-center h-48"
        style={{ color: "var(--cc-text-muted, #9ca3af)" }}
      >
        <span className="text-sm">No orders for this period</span>
      </div>
    );
  }

  return (
    <div className="rounded-2xl px-4 py-4 cc-input-pill">
      <h3 className="text-sm font-semibold mb-4" style={{ color: "var(--cc-text)" }}>
        Provider Frequency
      </h3>
      <ResponsiveContainer width="100%" height={Math.max(160, frequency.length * 40)}>
        <BarChart
          layout="vertical"
          data={frequency}
          margin={{ top: 4, right: 16, left: 8, bottom: 0 }}
        >
          <XAxis type="number" tick={{ fontSize: 11 }} allowDecimals={false} />
          <YAxis type="category" dataKey="name" width={120} tick={{ fontSize: 11 }} />
          <Tooltip />
          <Bar dataKey="count" name="Orders" fill="#6366f1" radius={[0, 4, 4, 0]} />
        </BarChart>
      </ResponsiveContainer>
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/AttendantFrequencyChart.test.tsx`
Expected: PASS (3 tests)

- [ ] **Step 5: Commit**

```bash
rtk git add app/frontend/features/Catalog/AttendantFrequencyChart.tsx app/frontend/features/Catalog/__tests__/AttendantFrequencyChart.test.tsx
rtk git commit -m "✨ Attendant frequency bar chart component"
```

---

### Task 6: `CatalogShowPage` + routes

**Files:**
- Create: `app/frontend/pages/CatalogShowPage.tsx`
- Modify: `app/frontend/App.tsx:72-78` (add import + two routes)
- Test: `app/frontend/features/Catalog/__tests__/CatalogShowPage.test.tsx`

**Interfaces:**
- Consumes: hooks/types from Task 4 (`useCatalogService`, `useCatalogProduct`, `useCatalogServiceReport`, `useCatalogProductReport`, `useCurrentUser`, `ReportDays`), `AttendantFrequencyChart` from Task 5, Catalyst `Heading`/`Badge`/`Button`/`Link`.
- Produces: routes `/catalogs/services/:id` and `/catalogs/products/:id` rendering the show page. Non-admins get `<Navigate to="/catalogs/services" replace />` once `useCurrentUser` resolves.

Admin gating detail: `useIsAdmin()` returns `false` while `useCurrentUser` is still loading, which would cause a premature redirect. The page therefore uses `useCurrentUser()` directly and only redirects when `!isLoading && !isAdmin`.

- [ ] **Step 1: Write the failing test**

```tsx
import { render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { CatalogShowPage } from "../../../pages/CatalogShowPage";

const mockService = {
  id: 1,
  code: "SVC-1",
  name: "Haircut",
  description: "Classic cut",
  price_cents: 35_000,
  status: "available",
  commission_rate: 30,
  max_commission_rate: 40,
  max_commission_amount_cents: 14_000,
  created_at: "2026-07-01T00:00:00Z",
  updated_at: "2026-07-10T00:00:00Z",
};

const mockReport = {
  days: 30,
  orders_count: 5,
  revenue_cents: 175_000,
  last_ordered_at: "2026-07-15T00:00:00Z",
  attendant_frequency: [
    { name: "Maria Cruz", count: 3 },
    { name: "Unassigned", count: 2 },
  ],
};

const adminUser = {
  id: 1,
  name: "Admin",
  organizations: [
    { id: "org-1", roles: ["admin"], current: true, organization: "Acme" },
  ],
};

const mockUseCurrentUser = jest.fn();
const mockUseCatalogServiceReport = jest.fn();

jest.mock("@/features/Catalog/useCatalog", () => ({
  useCatalogService: jest.fn(() => ({ data: mockService, isLoading: false })),
  useCatalogProduct: jest.fn(() => ({ data: undefined, isLoading: false })),
  useCatalogServiceReport: (...args: unknown[]) =>
    mockUseCatalogServiceReport(...args),
  useCatalogProductReport: jest.fn(() => ({
    data: undefined,
    isLoading: false,
  })),
  useCurrentUser: () => mockUseCurrentUser(),
}));

function renderPage() {
  return render(
    <MemoryRouter initialEntries={["/catalogs/services/1"]}>
      <Routes>
        <Route path="/catalogs/services/:id" element={<CatalogShowPage />} />
        <Route path="/catalogs/services" element={<div>catalog list</div>} />
      </Routes>
    </MemoryRouter>,
  );
}

describe("CatalogShowPage", () => {
  beforeEach(() => {
    mockUseCurrentUser.mockReturnValue({ data: adminUser, isLoading: false });
    mockUseCatalogServiceReport.mockReturnValue({
      data: mockReport,
      isLoading: false,
    });
  });

  it("renders item details and commission info", () => {
    renderPage();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.getByText("SVC-1")).toBeInTheDocument();
    expect(screen.getByText("Classic cut")).toBeInTheDocument();
    expect(screen.getByText("30%")).toBeInTheDocument();
    expect(screen.getByText("40%")).toBeInTheDocument();
    expect(screen.getByText("₱140.00")).toBeInTheDocument();
  });

  it("renders stat tiles from the report", () => {
    renderPage();
    expect(screen.getByText("5")).toBeInTheDocument();
    expect(screen.getByText("₱1,750.00")).toBeInTheDocument();
    expect(screen.getByText("Jul 15, 2026")).toBeInTheDocument();
  });

  it("defaults to the 30-day window and switches on pill click", () => {
    renderPage();
    expect(mockUseCatalogServiceReport).toHaveBeenLastCalledWith("1", 30);

    fireEvent.click(screen.getByRole("button", { name: "7d" }));
    expect(mockUseCatalogServiceReport).toHaveBeenLastCalledWith("1", 7);

    fireEvent.click(screen.getByRole("button", { name: "90d" }));
    expect(mockUseCatalogServiceReport).toHaveBeenLastCalledWith("1", 90);
  });

  it("redirects non-admins to the catalog list", () => {
    mockUseCurrentUser.mockReturnValue({
      data: {
        ...adminUser,
        organizations: [
          { id: "org-1", roles: ["staff"], current: true, organization: "Acme" },
        ],
      },
      isLoading: false,
    });
    renderPage();
    expect(screen.getByText("catalog list")).toBeInTheDocument();
    expect(screen.queryByText("Haircut")).not.toBeInTheDocument();
  });

  it("does not redirect while the current user is loading", () => {
    mockUseCurrentUser.mockReturnValue({ data: undefined, isLoading: true });
    renderPage();
    expect(screen.queryByText("catalog list")).not.toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/CatalogShowPage.test.tsx`
Expected: FAIL — cannot find module `../../../pages/CatalogShowPage`

- [ ] **Step 3: Write the page**

```tsx
import { useState } from "react";
import { useLocation, useParams, Navigate } from "react-router-dom";
import dayjs from "dayjs";
import { Badge } from "@/components/catalyst/badge";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import {
  useCatalogService,
  useCatalogProduct,
  useCatalogServiceReport,
  useCatalogProductReport,
  useCurrentUser,
  type ReportDays,
} from "@/features/Catalog/useCatalog";
import { AttendantFrequencyChart } from "@/features/Catalog/AttendantFrequencyChart";

const DAY_OPTIONS: ReportDays[] = [7, 30, 90];

function formatPrice(cents: number): string {
  return new Intl.NumberFormat("en-PH", {
    style: "currency",
    currency: "PHP",
  }).format(cents / 100);
}

function StatTile({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-2xl px-4 py-3 cc-input-pill">
      <p className="text-xs" style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
        {label}
      </p>
      <p className="text-lg font-semibold" style={{ color: "var(--cc-text)" }}>
        {value}
      </p>
    </div>
  );
}

export function CatalogShowPage() {
  const { id } = useParams<{ id: string }>();
  const location = useLocation();
  const kind = location.pathname.includes("/products/") ? "products" : "services";
  const [days, setDays] = useState<ReportDays>(30);

  const { data: me, isLoading: meLoading } = useCurrentUser();
  const currentOrg = me?.organizations?.find((o) => o.current);
  const isAdmin =
    currentOrg?.roles.some((r) => r === "admin" || r === "owner") ?? false;

  const serviceQuery = useCatalogService(kind === "services" ? id! : "");
  const productQuery = useCatalogProduct(kind === "products" ? id! : "");
  const serviceReport = useCatalogServiceReport(
    kind === "services" && isAdmin ? id! : "",
    days,
  );
  const productReport = useCatalogProductReport(
    kind === "products" && isAdmin ? id! : "",
    days,
  );

  const item = kind === "services" ? serviceQuery.data : productQuery.data;
  const itemLoading =
    kind === "services" ? serviceQuery.isLoading : productQuery.isLoading;
  const report = kind === "services" ? serviceReport.data : productReport.data;
  const reportLoading =
    kind === "services" ? serviceReport.isLoading : productReport.isLoading;

  if (!meLoading && !isAdmin) {
    return <Navigate to="/catalogs/services" replace />;
  }

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <Link
            href={`/catalogs/${kind}`}
            className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white"
          >
            ← Back to Catalog
          </Link>
          {itemLoading || !item ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <>
              <div className="flex items-center gap-3 mt-2">
                <Heading>{item.name}</Heading>
                <Badge color={item.status === "available" ? "green" : "zinc"}>
                  {item.status}
                </Badge>
              </div>
              <p className="text-sm text-zinc-400 font-mono mt-0.5">
                {item.code}
                {"sku" in item && item.sku ? ` · ${item.sku}` : ""}
              </p>
            </>
          )}
        </div>
        {item && (
          <Button outline href={`/catalogs/${kind}/${item.id}/edit`}>
            Edit
          </Button>
        )}
      </div>

      {item && (
        <div className="rounded-2xl px-4 py-4 cc-input-pill space-y-3">
          <div className="flex items-baseline justify-between">
            <span
              className="text-sm"
              style={{ color: "var(--cc-text-muted, #9ca3af)" }}
            >
              Price
            </span>
            <span className="font-medium">{formatPrice(item.price_cents)}</span>
          </div>
          <p className="text-sm" style={{ color: "var(--cc-text)" }}>
            {item.description || "No description"}
          </p>
          <div className="grid grid-cols-3 gap-4 text-sm pt-2 border-t border-zinc-200 dark:border-zinc-700">
            <div>
              <p style={{ color: "var(--cc-text-muted, #9ca3af)" }}>Commission</p>
              <p className="font-medium">{item.commission_rate}%</p>
            </div>
            <div>
              <p style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
                Max Commission
              </p>
              <p className="font-medium">{item.max_commission_rate}%</p>
            </div>
            <div>
              <p style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
                Max Commission ₱
              </p>
              <p className="font-medium">
                {formatPrice(item.max_commission_amount_cents)}
              </p>
            </div>
          </div>
        </div>
      )}

      <div className="flex items-center gap-1 p-1 rounded-xl bg-zinc-100 dark:bg-zinc-800 w-fit">
        {DAY_OPTIONS.map((option) => (
          <button
            key={option}
            type="button"
            onClick={() => setDays(option)}
            className="px-4 py-1.5 rounded-lg text-sm font-medium transition"
            style={
              days === option
                ? {
                    background: "var(--cc-accent)",
                    color: "var(--cc-accent-text)",
                  }
                : { color: "var(--cc-text)" }
            }
          >
            {option}d
          </button>
        ))}
      </div>

      <div className="grid grid-cols-3 gap-4">
        <StatTile
          label="Orders"
          value={report ? String(report.orders_count) : "—"}
        />
        <StatTile
          label="Revenue"
          value={report ? formatPrice(report.revenue_cents) : "—"}
        />
        <StatTile
          label="Last Ordered"
          value={
            report?.last_ordered_at
              ? dayjs(report.last_ordered_at).format("MMM D, YYYY")
              : "—"
          }
        />
      </div>

      <AttendantFrequencyChart
        frequency={report?.attendant_frequency}
        isLoading={reportLoading}
      />

      {item && (
        <p className="text-xs" style={{ color: "var(--cc-text-muted, #9ca3af)" }}>
          Created {dayjs(item.created_at).format("MMM D, YYYY")} · Updated{" "}
          {dayjs(item.updated_at).format("MMM D, YYYY")}
        </p>
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/CatalogShowPage.test.tsx`
Expected: PASS (5 tests). If the ₱ price assertions fail on the exact string, log the rendered output and match the actual `Intl.NumberFormat("en-PH")` formatting (node ICU may render `₱` as `PHP`) — adjust the test's expected strings to what `formatPrice` genuinely produces, not the implementation.

- [ ] **Step 5: Register routes in App.tsx**

Add the import next to the `CatalogPage` import (line 16):

```tsx
import { CatalogShowPage } from "@/pages/CatalogShowPage";
```

Add two routes after the existing `/catalogs/products/:id/edit` route (React Router ranks static segments like `new` above `:id`, so ordering is safe):

```tsx
<Route path="/catalogs/services/:id" element={<CatalogShowPage />} />
<Route path="/catalogs/products/:id" element={<CatalogShowPage />} />
```

- [ ] **Step 6: Run the full Catalog jest suite**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/`
Expected: PASS

- [ ] **Step 7: Commit**

```bash
rtk git add app/frontend/pages/CatalogShowPage.tsx app/frontend/features/Catalog/__tests__/CatalogShowPage.test.tsx app/frontend/App.tsx
rtk git commit -m "✨ Catalog show page with stats and provider frequency chart"
```

---

### Task 7: Link catalog list names to the show page

**Files:**
- Modify: `app/frontend/features/Catalog/CatalogList.tsx`
- Modify: `app/frontend/pages/CatalogPage.tsx:100-105` (pass `kind`)
- Test: `app/frontend/features/Catalog/__tests__/CatalogList.test.tsx` (update existing renders + new assertions)

**Interfaces:**
- Consumes: routes from Task 6.
- Produces: `CatalogList` gains a required `kind: "services" | "products"` prop. Item names render as accent links to `/catalogs/${kind}/${item.id}` **only for admins** (the show page is admin-gated; plain text for others).

- [ ] **Step 1: Update the failing tests first**

In `CatalogList.test.tsx`: read the file, then (a) wrap every `render(<CatalogList …/>)` in `<MemoryRouter>` (import from `react-router-dom`), (b) add `kind="services"` to every render, and (c) add these two tests:

```tsx
  it("links item names to the show page for admins", () => {
    render(
      <MemoryRouter>
        <CatalogList
          items={items}
          kind="services"
          isAdmin
          onEdit={jest.fn()}
          onDelete={jest.fn()}
        />
      </MemoryRouter>,
    );
    const link = screen.getByRole("link", { name: items[0].name });
    expect(link).toHaveAttribute("href", `/catalogs/services/${items[0].id}`);
  });

  it("renders plain text names for non-admins", () => {
    render(
      <MemoryRouter>
        <CatalogList
          items={items}
          kind="services"
          isAdmin={false}
          onEdit={jest.fn()}
          onDelete={jest.fn()}
        />
      </MemoryRouter>,
    );
    expect(
      screen.queryByRole("link", { name: items[0].name }),
    ).not.toBeInTheDocument();
  });
```

(Adapt `items` to whatever fixture variable the test file already uses.)

- [ ] **Step 2: Run to verify failures**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/CatalogList.test.tsx`
Expected: FAIL (missing `kind` prop / no links rendered)

- [ ] **Step 3: Update CatalogList**

In `CatalogList.tsx`:

Add the import:

```tsx
import { Link } from "react-router-dom";
```

Extend Props:

```tsx
type Props = {
  items: CatalogItem[];
  kind: "services" | "products";
  isAdmin: boolean;
  onEdit: (id: number) => void;
  onDelete: (id: number) => void;
};
```

Update the component signature to destructure `kind`, and replace the name cell:

```tsx
            <TableCell className="font-medium">
              {isAdmin ? (
                <Link
                  to={`/catalogs/${kind}/${item.id}`}
                  className="hover:underline"
                  style={{ color: "var(--cc-accent)" }}
                >
                  {item.name}
                </Link>
              ) : (
                item.name
              )}
            </TableCell>
```

In `CatalogPage.tsx`, pass the prop:

```tsx
        <CatalogList
          items={items}
          kind={tab}
          isAdmin={isAdmin}
          onEdit={handleEdit}
          onDelete={handleDelete}
        />
```

- [ ] **Step 4: Run the Catalog jest suite**

Run: `rtk npm test -- app/frontend/features/Catalog/__tests__/`
Expected: PASS (CatalogPage tests already render inside MemoryRouter)

- [ ] **Step 5: Commit**

```bash
rtk git add app/frontend/features/Catalog/CatalogList.tsx app/frontend/features/Catalog/__tests__/CatalogList.test.tsx app/frontend/pages/CatalogPage.tsx
rtk git commit -m "💄 Link catalog item names to show page (admin only)"
```

---

### Task 8: Full verification

- [ ] **Step 1: Backend suite for touched areas**

Run: `rtk proxy with-rvm bin/rspec spec/domains/catalog spec/requests/api/catalog`
Expected: all PASS

- [ ] **Step 2: Frontend suite**

Run: `rtk npm test -- app/frontend/features/Catalog`
Expected: all PASS

- [ ] **Step 3: Lint**

Run: `rtk proxy with-rvm bin/rubocop app/domains/catalog app/controllers/api/catalog app/policies/catalog config/routes/api.rb spec/domains/catalog spec/requests/api/catalog`
Run: `rtk lint app/frontend/features/Catalog app/frontend/pages/CatalogShowPage.tsx app/frontend/pages/CatalogPage.tsx app/frontend/App.tsx`
Expected: no offenses; fix any that appear.

- [ ] **Step 4: Update knowledge graph**

Run: `graphify update .`

- [ ] **Step 5: Report**

Summarize: endpoints added, page routes, test counts, anything skipped or flagged.
