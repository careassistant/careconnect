# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::Customers::InvoicesController", type: :request do
  let(:account) { create(:account) }
  let(:customer) { create(:customer_record) }

  before { sign_in account }

  describe "GET /api/customers/:id/invoices" do
    it "returns only inbound invoices billed to this customer, newest first" do
      old_invoice = create(:commerce_invoice, :inbound, :paid, recipient: customer)
      old_invoice.update_column(:created_at, 2.days.ago)
      new_invoice = create(:commerce_invoice, :inbound, :issued, recipient: customer)
      new_invoice.update_column(:created_at, 1.day.ago)
      create(:commerce_invoice, :outbound, :paid) # different recipient, outbound — must not appear
      create(:commerce_invoice, :outbound, :paid, recipient: customer) # same customer, but outbound — must not appear

      get "/api/customers/#{customer.hashid}/invoices"

      expect(response).to have_http_status(:ok)
      receipts = response.parsed_body.map { |i| i["receipt_number"] }
      expect(receipts).to eq([new_invoice.receipt_number, old_invoice.receipt_number])
    end

    it "paginates with the before cursor" do
      inv1 = create(:commerce_invoice, :inbound, :paid, recipient: customer)
      inv1.update_column(:created_at, 1.day.ago)
      inv2 = create(:commerce_invoice, :inbound, :paid, recipient: customer)
      inv2.update_column(:created_at, 2.days.ago)

      get "/api/customers/#{customer.hashid}/invoices", params: {per_page: "1"}
      first_page = response.parsed_body
      expect(first_page.size).to eq(1)
      expect(first_page.first["receipt_number"]).to eq(inv1.receipt_number)

      get "/api/customers/#{customer.hashid}/invoices", params: {per_page: "1", before: first_page.first["created_at"]}
      second_page = response.parsed_body
      expect(second_page.first["receipt_number"]).to eq(inv2.receipt_number)
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}/invoices"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end
end
