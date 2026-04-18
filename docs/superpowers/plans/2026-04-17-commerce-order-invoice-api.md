# Commerce Order & Invoice API Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement three REST endpoints — `DELETE /api/orders/:id/line_items/:line_item_id`, `POST /api/invoices`, `GET /api/invoices/:id` — to support the checkout payment flow.

**Architecture:** Extend `InvoiceIssuance::Dispatch` with a `force_recipient` option for multi-order combined invoicing, add two new controllers under `Api::`, and protect everything with tenant-scoped error responses from `Api::BaseController`.

**Tech Stack:** Rails 8, Dry::Initializer (ApplicationBase), money-rails, RSpec request specs, FactoryBot, Devise test helpers.

---

## File Map

| Action | File |
|---|---|
| Modify | `app/domains/commerce/models/commerce/concerns/invoice_issuance.rb` |
| Modify | `config/routes/api.rb` |
| Modify | `app/controllers/api/base_controller.rb` |
| Create | `app/controllers/api/orders/line_items_controller.rb` |
| Create | `app/controllers/api/invoices_controller.rb` |
| Create | `spec/models/commerce/concerns/invoice_issuance_spec.rb` |
| Create | `spec/requests/api/orders/line_items_spec.rb` |
| Create | `spec/requests/api/invoices_spec.rb` |

---

## Task 1: Dispatch — force_recipient + multi-order guard

**Files:**
- Modify: `app/domains/commerce/models/commerce/concerns/invoice_issuance.rb`
- Create: `spec/models/commerce/concerns/invoice_issuance_spec.rb`

### Background

`InvoiceIssuance::Dispatch` currently groups orders by their own `.customer` to determine invoice recipients. We need two changes:
1. A `force_recipient` option that overrides that grouping (all orders billed to one customer).
2. A guard that raises `ArgumentError` when more than one order is given but no recipient is forced — preventing accidental split invoices.

The existing instance-level `issue_invoice` (single order path) is unchanged: it calls `self.class.issue_invoice([self])` which always passes a 1-element array, so the guard never triggers.

- [ ] **Step 1: Write the failing specs**

```ruby
# spec/models/commerce/concerns/invoice_issuance_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::InvoiceIssuance::Dispatch do
  let(:customer_a)        { create(:customer_record) }
  let(:customer_b)        { create(:customer_record) }
  let(:override_customer) { create(:customer_record) }
  let(:order_a)           { create(:commerce_order, :with_service_item, :checking_out, customer: customer_a) }
  let(:order_b)           { create(:commerce_order, :with_service_item, :checking_out, customer: customer_b) }

  describe "force_recipient" do
    it "groups all orders under the given customer, producing one invoice" do
      invoice = Commerce::Order
        .where(id: [order_a.id, order_b.id])
        .issue_invoice(recipient: override_customer)
        .dispatch_inbound

      expect(invoice).to be_a(Commerce::Invoice)
      expect(invoice.recipient).to eq(override_customer)
    end

    it "raises ArgumentError when multi-order and no recipient is given" do
      expect {
        Commerce::Order
          .where(id: [order_a.id, order_b.id])
          .issue_invoice
          .dispatch_inbound
      }.to raise_error(ArgumentError, "recipient required for multi-order invoices")
    end

    it "does not raise when a single order is given without a recipient" do
      expect {
        Commerce::Order
          .where(id: [order_a.id])
          .issue_invoice
          .dispatch_inbound
      }.not_to raise_error
    end
  end
end
```

- [ ] **Step 2: Run specs to verify they fail**

```bash
bundle exec rspec spec/models/commerce/concerns/invoice_issuance_spec.rb
```

Expected: 3 failures — `issue_invoice` doesn't accept a `recipient:` keyword yet.

- [ ] **Step 3: Implement the changes**

Open `app/domains/commerce/models/commerce/concerns/invoice_issuance.rb`.

**3a — Update `issue_invoice` class method** to accept `recipient:` keyword:

```ruby
# Replace this:
def issue_invoice(collection = nil)
  Dispatch.new(
    orders:         collection.presence || all,
    recipient:       @issue_invoice_to,
    commission_to:   @approve_commission_to,
    line_items_via:  @invoice_line_items_via
  )
end

# With this:
def issue_invoice(collection = nil, recipient: nil)
  Dispatch.new(
    orders:          collection.presence || all,
    recipient:       @issue_invoice_to,
    commission_to:   @approve_commission_to,
    line_items_via:  @invoice_line_items_via,
    force_recipient: recipient
  )
end
```

**3b — Add `force_recipient` option to `Dispatch`** and update `to`:

```ruby
class Dispatch < ApplicationBase
  option :orders
  option :recipient
  option :commission_to
  option :line_items_via
  option :force_recipient, default: proc { nil }   # ← add this line

  def dispatch_inbound
    to(:inbound)
  end

  def dispatch_outbound
    to(:outbound)
  end

  private

  def to(direction)
    orders_array = orders.to_a
    if orders_array.size > 1 && force_recipient.nil?
      raise ArgumentError, "recipient required for multi-order invoices"
    end

    @direction = direction
    ApplicationRecord.transaction do
      groups   = force_recipient ? { force_recipient => orders_array } : orders_array.group_by(&recipient)
      invoices = groups.map { |rcpt, grp| create_invoice(rcpt, grp) }
      invoices.one? ? invoices.first : invoices
    end
  end

  # build_invoice_items, finalize_invoice — unchanged
end
```

- [ ] **Step 4: Run specs to verify they pass**

```bash
bundle exec rspec spec/models/commerce/concerns/invoice_issuance_spec.rb
```

Expected: 3 examples, 0 failures.

- [ ] **Step 5: Ensure existing invoice issuance specs still pass**

```bash
bundle exec rspec spec/models/commerce/invoice_spec.rb spec/models/commerce/order_spec.rb
```

Expected: 0 failures.

---

## Task 2: Routes

**Files:**
- Modify: `config/routes/api.rb`

- [ ] **Step 1: Add the three routes**

```ruby
# config/routes/api.rb
# frozen_string_literal: true

namespace :api do
  namespace :assistant do
    resources :messages, only: [:index]
  end

  resources :orders, only: [] do
    resources :line_items, only: [:destroy], module: :orders
  end

  resources :invoices, only: [:create, :show]
end
```

`module: :orders` nests the controller under `Api::Orders::LineItemsController`.
`resources :invoices` maps to `Api::InvoicesController`.

- [ ] **Step 2: Verify routes are registered**

```bash
bundle exec rails routes | grep api/orders
bundle exec rails routes | grep api/invoices
```

Expected output includes:
```
DELETE /api/orders/:order_id/line_items/:id  api/orders/line_items#destroy
POST   /api/invoices                         api/invoices#create
GET    /api/invoices/:id                     api/invoices#show
```

---

## Task 3: BaseController — error helper

**Files:**
- Modify: `app/controllers/api/base_controller.rb`

Controllers need a consistent way to render JSON error responses. Add a private `render_error` helper.

- [ ] **Step 1: Add the helper**

```ruby
# app/controllers/api/base_controller.rb
# frozen_string_literal: true

module Api
  class BaseController < ApplicationController
    protect_from_forgery with: :exception
    before_action :authenticate_account!
    before_action :switch_tenant!, if: :account_signed_in?

    private

    def render_error(key, status, details: nil)
      payload = { error: key }
      payload[:details] = details if details
      render json: payload, status: status
    end
  end
end
```

- [ ] **Step 2: Verify no syntax errors**

```bash
bundle exec ruby -e "require_relative 'app/controllers/api/base_controller'"
```

---

## Task 4: DELETE /api/orders/:order_id/line_items/:id

**Files:**
- Create: `app/controllers/api/orders/line_items_controller.rb`
- Create: `spec/requests/api/orders/line_items_spec.rb`

### Rules
- Returns 404 if the order doesn't exist.
- Returns 404 if the line item doesn't exist or belongs to a different order.
- Returns 422 `order_not_modifiable` if the order is in a terminal status (`completed`, `cancelled`, `refunded`).
- Returns 422 `last_item` **without destroying** if the item is the only one on the order — the frontend shows a cancel-order modal in this case.
- On success: destroys the item, calls `order.save!` to recalculate totals (no `after_destroy` callback exists on `OrderItem` by design), returns 204.

- [ ] **Step 1: Write the failing request spec**

```ruby
# spec/requests/api/orders/line_items_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::Orders::LineItemsController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "DELETE /api/orders/:order_id/line_items/:id" do
    context "with two items on the order" do
      let(:order)    { create(:commerce_order, :checking_out) }
      let!(:item_one) { create(:commerce_order_item, :service, order: order) }
      let!(:item_two) { create(:commerce_order_item, :service, order: order) }

      it "destroys the item and returns 204" do
        expect {
          delete "/api/orders/#{order.id}/line_items/#{item_one.id}"
        }.to change { order.line_items.reload.count }.by(-1)

        expect(response).to have_http_status(:no_content)
      end
    end

    context "when the order does not exist" do
      it "returns 404 order_not_found" do
        delete "/api/orders/0/line_items/1"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("order_not_found")
      end
    end

    context "when the line item belongs to a different order" do
      let(:order)       { create(:commerce_order, :checking_out) }
      let(:other_order) { create(:commerce_order, :checking_out) }
      let!(:other_item) { create(:commerce_order_item, :service, order: other_order) }

      it "returns 404 line_item_not_found" do
        delete "/api/orders/#{order.id}/line_items/#{other_item.id}"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("line_item_not_found")
      end
    end

    context "when the order is completed" do
      let!(:order_with_item) do
        o = create(:commerce_order, :with_service_item)
        o.update_columns(status: "completed", completed_at: Time.current)
        o
      end

      it "returns 422 order_not_modifiable" do
        item = order_with_item.line_items.first
        delete "/api/orders/#{order_with_item.id}/line_items/#{item.id}"
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("order_not_modifiable")
      end
    end

    context "when the item is the only one on the order" do
      let(:order)       { create(:commerce_order, :checking_out) }
      let!(:only_item)  { create(:commerce_order_item, :service, order: order) }

      it "returns 422 last_item and does not destroy the item" do
        expect {
          delete "/api/orders/#{order.id}/line_items/#{only_item.id}"
        }.not_to change { order.line_items.reload.count }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("last_item")
      end
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

```bash
bundle exec rspec spec/requests/api/orders/line_items_spec.rb
```

Expected: failures — controller doesn't exist yet.

- [ ] **Step 3: Create the controller**

```ruby
# app/controllers/api/orders/line_items_controller.rb
# frozen_string_literal: true

module Api
  module Orders
    class LineItemsController < Api::BaseController
      before_action :set_order
      before_action :set_line_item

      def destroy
        return render_error(:order_not_modifiable, :unprocessable_entity) unless @order.modifiable?
        return render_error(:last_item, :unprocessable_entity) if @order.line_items.count == 1

        @line_item.destroy!
        @order.save!
        head :no_content
      end

      private

      def set_order
        @order = Commerce::Order.find(params[:order_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:order_not_found, :not_found)
      end

      def set_line_item
        return unless @order

        @line_item = @order.line_items.find(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:line_item_not_found, :not_found)
      end
    end
  end
end
```

- [ ] **Step 4: Run specs to verify they pass**

```bash
bundle exec rspec spec/requests/api/orders/line_items_spec.rb
```

Expected: 5 examples, 0 failures.

---

## Task 5: POST /api/invoices

**Files:**
- Create: `app/controllers/api/invoices_controller.rb`
- Create: `spec/requests/api/invoices_spec.rb`

### Rules
- `order_ids` is required and non-empty.
- `recipient_name` is required when `order_ids.length > 1`.
- All orders must exist; missing IDs → 404 with the missing IDs in `details`.
- All orders must be in `checking_out` status; others → 422 with offending IDs and statuses in `details`.
- Issue combined invoice via `Commerce::Order.where(id: order_ids).issue_invoice(recipient:).dispatch_inbound`.
  - Single order: `recipient` is nil — invoice recipient derived from the order's `.customer`.
  - Multi-order: `recipient` is `Customer::Record.find_or_create_by!(name: recipient_name)`.
- Transition each order to `completed` — the `on_completed` callback is a no-op because `finalize_invoice` already set `invoice_id` via `update_columns`.
- Record payment with `invoice.payments.create!`.
- Entire flow wrapped in a transaction — a `RecordInvalid` on payment rolls back invoice + order status changes.

- [ ] **Step 1: Write the failing request spec**

```ruby
# spec/requests/api/invoices_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Api::InvoicesController", type: :request do
  let(:account)  { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "POST /api/invoices" do
    context "single order" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "creates invoice, completes order, records payment, returns 201" do
        post "/api/invoices", params: {
          order_ids: [order.id],
          payment: { method: "cash", tendered_cents: order.reload.total_cents + 5000 }
        }

        expect(response).to have_http_status(:created)
        expect(response.parsed_body).to include("receipt_number", "status", "total_cents")
        expect(order.reload.status).to eq("completed")
        expect(Commerce::Invoice.last.payments.count).to eq(1)
      end
    end

    context "multi-order with recipient_name" do
      let(:customer_b) { create(:customer_record) }
      let(:order_a)    { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }
      let(:order_b)    { create(:commerce_order, :checking_out, :with_service_item, customer: customer_b) }

      it "creates one combined invoice billed to the named recipient" do
        order_a.reload
        order_b.reload
        total = order_a.total_cents + order_b.total_cents

        expect {
          post "/api/invoices", params: {
            order_ids:      [order_a.id, order_b.id],
            recipient_name: "Maria Santos",
            payment:        { method: "cash", tendered_cents: total + 5000 }
          }
        }.to change(Commerce::Invoice, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(order_a.reload.status).to eq("completed")
        expect(order_b.reload.status).to eq("completed")
        expect(Commerce::Invoice.last.recipient.name).to eq("Maria Santos")
      end
    end

    context "when order_ids is blank" do
      it "returns 422 order_ids_blank" do
        post "/api/invoices", params: { payment: { method: "cash", tendered_cents: 10_000 } }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("order_ids_blank")
      end
    end

    context "when recipient_name is missing on multi-order" do
      let(:order_a) { create(:commerce_order, :checking_out, :with_service_item) }
      let(:order_b) { create(:commerce_order, :checking_out, :with_service_item) }

      it "returns 422 recipient_name_required" do
        post "/api/invoices", params: {
          order_ids: [order_a.id, order_b.id],
          payment:   { method: "cash", tendered_cents: 10_000 }
        }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("recipient_name_required")
      end
    end

    context "when an order does not exist" do
      it "returns 404 orders_not_found with missing ids" do
        post "/api/invoices", params: {
          order_ids: [0],
          payment:   { method: "cash", tendered_cents: 10_000 }
        }
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("orders_not_found")
        expect(response.parsed_body.dig("details", "order_ids")).to include(0)
      end
    end

    context "when an order is not checking_out" do
      let(:order) { create(:commerce_order, :with_service_item) }

      it "returns 422 orders_not_ready with offending ids and statuses" do
        post "/api/invoices", params: {
          order_ids: [order.id],
          payment:   { method: "cash", tendered_cents: 10_000 }
        }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("orders_not_ready")
        expect(response.parsed_body.dig("details", "order_ids")).to include(order.id)
      end
    end

    context "when payment is invalid (tendered less than total)" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "returns 422 and rolls back — no invoice created, order stays checking_out" do
        invoice_count = Commerce::Invoice.count

        post "/api/invoices", params: {
          order_ids: [order.id],
          payment:   { method: "cash", tendered_cents: 1 }
        }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(Commerce::Invoice.count).to eq(invoice_count)
        expect(order.reload.status).to eq("checking_out")
      end
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

```bash
bundle exec rspec spec/requests/api/invoices_spec.rb
```

Expected: failures — controller doesn't exist yet.

- [ ] **Step 3: Create the controller**

```ruby
# app/controllers/api/invoices_controller.rb
# frozen_string_literal: true

module Api
  class InvoicesController < Api::BaseController
    def create
      order_ids = invoice_params[:order_ids]
      return render_error(:order_ids_blank, :unprocessable_entity) if order_ids.blank?

      if order_ids.size > 1 && invoice_params[:recipient_name].blank?
        return render_error(:recipient_name_required, :unprocessable_entity)
      end

      orders        = Commerce::Order.where(id: order_ids).to_a
      not_found_ids = order_ids.map(&:to_i) - orders.map(&:id)
      if not_found_ids.any?
        return render_error(:orders_not_found, :not_found, details: { order_ids: not_found_ids })
      end

      not_ready = orders.reject(&:checking_out?)
      if not_ready.any?
        details = {
          order_ids: not_ready.map(&:id),
          statuses:  not_ready.each_with_object({}) { |o, h| h[o.id] = o.status }
        }
        return render_error(:orders_not_ready, :unprocessable_entity, details: details)
      end

      invoice = nil
      ApplicationRecord.transaction do
        recipient = if order_ids.size > 1
          Customer::Record.find_or_create_by!(name: invoice_params[:recipient_name])
        end

        invoice = Commerce::Order
          .where(id: order_ids)
          .issue_invoice(recipient:)
          .dispatch_inbound

        orders.each { |o| o.update!(status: :completed) }

        invoice.payments.create!(
          method:         invoice_params.dig(:payment, :method),
          amount:         invoice.total,
          tendered_cents: invoice_params.dig(:payment, :tendered_cents).to_i,
          change_cents:   invoice_params.dig(:payment, :tendered_cents).to_i - invoice.total_cents
        )
      end

      render json: invoice, status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: { errors: e.record.errors.full_messages }, status: :unprocessable_entity
    end

    private

    def invoice_params
      params.permit(:recipient_name, order_ids: [], payment: [:method, :tendered_cents])
    end
  end
end
```

- [ ] **Step 4: Run specs to verify they pass**

```bash
bundle exec rspec spec/requests/api/invoices_spec.rb -e "POST"
```

Expected: 7 examples, 0 failures.

---

## Task 6: GET /api/invoices/:id

**Files:**
- Modify: `app/controllers/api/invoices_controller.rb`
- Modify: `spec/requests/api/invoices_spec.rb`

- [ ] **Step 1: Add the failing spec**

Add to the bottom of `spec/requests/api/invoices_spec.rb`:

```ruby
  describe "GET /api/invoices/:id" do
    let(:invoice) { create(:commerce_invoice, :issued) }

    it "returns the invoice JSON with key fields" do
      get "/api/invoices/#{invoice.id}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("receipt_number", "status", "total_cents", "direction")
    end

    context "when the invoice does not exist" do
      it "returns 404 invoice_not_found" do
        get "/api/invoices/0"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("invoice_not_found")
      end
    end
  end
```

- [ ] **Step 2: Run to verify it fails**

```bash
bundle exec rspec spec/requests/api/invoices_spec.rb -e "GET"
```

Expected: failures — `show` action doesn't exist yet.

- [ ] **Step 3: Add `show` to the existing invoices controller**

Open `app/controllers/api/invoices_controller.rb` (created in Task 5) and insert the `show` action between `create` and `private`:

```ruby
def show
  invoice = Commerce::Invoice.find(params[:id])
  render json: invoice
rescue ActiveRecord::RecordNotFound
  render_error(:invoice_not_found, :not_found)
end
```

- [ ] **Step 4: Run all invoice specs**

```bash
bundle exec rspec spec/requests/api/invoices_spec.rb
```

Expected: 9 examples, 0 failures.

---

## Task 7: Full suite verification

- [ ] **Step 1: Run all commerce model specs**

```bash
bundle exec rspec spec/models/commerce/
```

Expected: 0 failures.

- [ ] **Step 2: Run all new request specs**

```bash
bundle exec rspec spec/requests/api/
```

Expected: 0 failures.

- [ ] **Step 3: Run RuboCop on changed files**

```bash
bundle exec rubocop \
  app/domains/commerce/models/commerce/concerns/invoice_issuance.rb \
  app/controllers/api/base_controller.rb \
  app/controllers/api/orders/line_items_controller.rb \
  app/controllers/api/invoices_controller.rb \
  config/routes/api.rb
```

Fix any offenses before proceeding.
