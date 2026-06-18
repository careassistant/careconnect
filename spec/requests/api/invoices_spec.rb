# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::InvoicesController", type: :request do
  let(:account)  { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "POST /api/invoices" do
    context "single order" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "creates invoice, completes order, records payment, returns 201" do
        post "/api/invoices", params: {
          order_ids: [order.hashid],
          payment:   { method: "cash", tendered_cents: order.reload.total_cents + 5000 }
        }

        expect(response).to have_http_status(:created)
        expect(response.parsed_body).to include("receipt_number", "status", "total")
        expect(order.reload.status).to eq("completed")
        expect(Commerce::Invoice.last.payments.count).to eq(1)
      end

      context "when an open cashier exists for the account" do
        let!(:cashier) { create(:commerce_cashier, account: account) }

        it "stamps the invoice with the current cashier" do
          post "/api/invoices", params: {
            order_ids: [order.hashid],
            payment:   { method: "cash", tendered_cents: order.reload.total_cents + 5000 }
          }

          expect(response).to have_http_status(:created)
          expect(Commerce::Invoice.last.cashier).to eq(cashier)
        end
      end

      context "when no cashier is open for the account" do
        it "creates the invoice with cashier nil" do
          post "/api/invoices", params: {
            order_ids: [order.hashid],
            payment:   { method: "cash", tendered_cents: order.reload.total_cents + 5000 }
          }

          expect(response).to have_http_status(:created)
          expect(Commerce::Invoice.last.cashier).to be_nil
        end
      end
    end

    context "multi-order with recipient_name" do
      let(:customer_b) { create(:customer_record) }
      let(:order_a)    { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }
      let(:order_b)    { create(:commerce_order, :checking_out, :with_service_item, customer: customer_b) }

      it "creates one combined invoice billed to the named recipient" do
        total = order_a.reload.total_cents + order_b.reload.total_cents

        expect {
          post "/api/invoices", params: {
            order_ids:      [order_a.hashid, order_b.hashid],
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
          order_ids: [order_a.hashid, order_b.hashid],
          payment:   { method: "cash", tendered_cents: 10_000 }
        }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("recipient_name_required")
      end
    end

    context "when an order does not exist" do
      it "returns 404 orders_not_found" do
        order = create(:commerce_order, :checking_out, :with_service_item, customer: customer)
        hashid = order.hashid
        order.destroy!

        post "/api/invoices", params: {
          order_ids: [hashid],
          payment:   { method: "cash", tendered_cents: 10_000 }
        }
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("orders_not_found")
      end
    end

    context "when an order is not checking_out" do
      let(:order) { create(:commerce_order, :with_service_item) }

      it "returns 422 orders_not_ready with offending ids and statuses" do
        post "/api/invoices", params: {
          order_ids: [order.hashid],
          payment:   { method: "cash", tendered_cents: 10_000 }
        }
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("orders_not_ready")
        expect(response.parsed_body.dig("details", "order_ids")).to include(order.id)
      end
    end

    context "when cash tendered is less than order total" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "returns 422 tendered_insufficient before creating anything" do
        invoice_count = Commerce::Invoice.count

        post "/api/invoices", params: {
          order_ids: [order.hashid],
          payment:   { method: "cash", tendered_cents: 1 }
        }

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("tendered_insufficient")
        expect(Commerce::Invoice.count).to eq(invoice_count)
        expect(order.reload.status).to eq("checking_out")
      end

      it "does not trigger the guard for non-cash payment methods" do
        post "/api/invoices", params: {
          order_ids: [order.hashid],
          payment:   { method: "card", tendered_cents: 1 }
        }

        expect(response).to have_http_status(:created)
      end
    end

    context "when payment method is not cash" do
      let(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "creates the invoice but records no payment" do
        post "/api/invoices", params: {
          order_ids: [order.hashid],
          payment:   { method: "card", tendered_cents: order.reload.total_cents }
        }

        expect(response).to have_http_status(:created)
        expect(order.reload.status).to eq("completed")
        expect(Commerce::Invoice.last.payments.count).to eq(0)
      end
    end
  end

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

  describe "GET /api/invoices/:id" do
    let(:invoice) { create(:commerce_invoice, :issued) }

    it "returns the invoice JSON with key fields" do
      get "/api/invoices/#{invoice.hashid}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("id", "receipt_number", "status", "total")
      expect(body).not_to include("total_cents", "direction")
    end

    context "when the invoice does not exist" do
      it "returns 404 invoice_not_found" do
        hashid = invoice.hashid
        invoice.destroy!
        get "/api/invoices/#{hashid}"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("invoice_not_found")
      end
    end
  end

  describe "GET /api/invoices" do
    let(:customer) { create(:customer_record) }

    def paid_invoice(created_at:)
      sign_in account
      order = create(:commerce_order, :checking_out, :with_service_item, customer: customer)
      post "/api/invoices", params: {
        order_ids: [order.hashid],
        payment: { method: "cash", tendered_cents: order.reload.total_cents + 100 }
      }
      Commerce::Invoice.last.tap { |i| i.update_column(:created_at, created_at) }
    end

    it "returns paid inbound invoices within the default period (week), newest first" do
      paid_invoice(created_at: 3.days.ago)
      paid_invoice(created_at: 10.days.ago) # outside week window

      sign_in account
      get "/api/invoices"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body.size).to eq(1)
      expect(body.first).to include("receipt_number", "total", "created_at")
    end

    it "respects the period param" do
      paid_invoice(created_at: 8.days.ago)

      sign_in account
      get "/api/invoices", params: { period: "two_weeks" }

      expect(response.parsed_body.size).to eq(1)
    end

    it "paginates with the before cursor" do
      inv1 = paid_invoice(created_at: 1.day.ago)
      inv2 = paid_invoice(created_at: 2.days.ago)

      sign_in account
      get "/api/invoices", params: { period: "week", per_page: "1" }
      first_page = response.parsed_body
      expect(first_page.size).to eq(1)
      expect(first_page.first["receipt_number"]).to eq(inv1.receipt_number)

      sign_in account
      get "/api/invoices", params: {
        period: "week", per_page: "1", before: first_page.first["created_at"]
      }
      second_page = response.parsed_body
      expect(second_page.first["receipt_number"]).to eq(inv2.receipt_number)
    end

    it "ignores an unparseable before cursor and returns results normally" do
      paid_invoice(created_at: 1.day.ago)

      sign_in account
      get "/api/invoices", params: { period: "week", before: "not-a-date" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.size).to eq(1)
    end

    context "with current_cashier filter" do
      it "returns only invoices stamped with the current open cashier" do
        # Invoice created before a cashier is open — cashier will be nil.
        invoice_no_cashier = paid_invoice(created_at: 3.days.ago)

        cashier = create(:commerce_cashier, account: account)

        # Invoice created while cashier is open — stamped with the cashier.
        invoice_with_cashier = paid_invoice(created_at: 2.days.ago)

        sign_in account
        get "/api/invoices", params: { period: "month" }
        expect(response.parsed_body.size).to eq(2)

        sign_in account
        get "/api/invoices", params: { period: "month", current_cashier: "true" }
        receipt_numbers = response.parsed_body.map { |i| i["receipt_number"] }
        expect(receipt_numbers).to include(invoice_with_cashier.receipt_number)
        expect(receipt_numbers).not_to include(invoice_no_cashier.receipt_number)
      end

      it "returns invoices with nil cashier when no cashier is open" do
        invoice_no_cashier = paid_invoice(created_at: 1.day.ago)

        sign_in account
        get "/api/invoices", params: { period: "week", current_cashier: "true" }

        receipt_numbers = response.parsed_body.map { |i| i["receipt_number"] }
        expect(receipt_numbers).to include(invoice_no_cashier.receipt_number)
      end
    end
  end
end
