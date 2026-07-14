# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API::CustomersController", type: :request do
  let(:account) { create(:account) }

  before { sign_in account }

  describe "GET /api/customers" do
    let!(:identified) { create(:customer_record, name: "Jane Cruz") }
    let!(:anonymous_recent) { create(:customer_record, :anonymous, name: "Walk In A") }
    let!(:anonymous_old) do
      create(:customer_record, :anonymous, name: "Walk In B").tap { |c| c.update_column(:created_at, 10.days.ago) }
    end

    it "defaults to identified customers only" do
      get "/api/customers"

      expect(response).to have_http_status(:ok)
      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Jane Cruz")
    end

    it "returns only anonymous customers created within the last 7 days for scope=anonymous" do
      get "/api/customers", params: {scope: "anonymous"}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Walk In A")
    end

    it "ignores a client-supplied created_at override and still caps anonymous at 7 days" do
      get "/api/customers", params: {scope: "anonymous", created_at: 30.days.ago.iso8601}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).not_to include("Walk In B")
    end

    it "returns identified plus recent anonymous customers for scope=all" do
      get "/api/customers", params: {scope: "all"}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Jane Cruz", "Walk In A")
    end

    it "filters by name search" do
      get "/api/customers", params: {q: "Jane"}

      names = response.parsed_body.map { |c| c["name"] }
      expect(names).to contain_exactly("Jane Cruz")
    end
  end

  describe "GET /api/customers/:id" do
    let(:customer) { create(:customer_record, name: "Jane Cruz") }

    it "returns the customer JSON with key fields" do
      get "/api/customers/#{customer.hashid}"

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body).to include("id", "name", "email", "msisdn", "identified", "full_address", "age", "birth_date")
      expect(body["identified"]).to be true
    end

    context "when anonymous" do
      let(:customer) { create(:customer_record, :anonymous, name: "Walk In") }

      it "reports identified as false" do
        get "/api/customers/#{customer.hashid}"
        expect(response.parsed_body["identified"]).to be false
      end
    end

    context "when the customer does not exist" do
      it "returns 404 customer_not_found" do
        hashid = customer.hashid
        customer.destroy!
        get "/api/customers/#{hashid}"
        expect(response).to have_http_status(:not_found)
        expect(response.parsed_body["error"]).to eq("customer_not_found")
      end
    end
  end

  describe "POST /api/customers" do
    it "creates a customer with email" do
      expect do
        post "/api/customers", params: {name: "Maria Santos", email: "maria@example.com"}
      end.to change(Customer::Record, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(response.parsed_body["name"]).to eq("Maria Santos")
    end

    it "creates a customer with phone only" do
      post "/api/customers", params: {name: "Maria Santos", msisdn: "+639171234567"}
      expect(response).to have_http_status(:created)
    end

    it "returns 422 contact_required when neither email nor phone is given" do
      expect do
        post "/api/customers", params: {name: "Maria Santos"}
      end.not_to change(Customer::Record, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("contact_required")
    end

    it "returns 422 with validation errors for an invalid email" do
      post "/api/customers", params: {name: "Maria Santos", email: "not-an-email"}
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["errors"]).to be_present
    end
  end

  describe "PATCH /api/customers/:id" do
    let(:customer) { create(:customer_record, name: "Jane Cruz") }

    it "updates the customer's name" do
      patch "/api/customers/#{customer.hashid}", params: {name: "Jane C. Reyes"}
      expect(response).to have_http_status(:ok)
      expect(customer.reload.name).to eq("Jane C. Reyes")
    end

    context "when the customer is anonymous and gains an email" do
      let(:customer) { create(:customer_record, :anonymous, name: "Walk In") }

      it "identifies the customer" do
        patch "/api/customers/#{customer.hashid}", params: {email: "walkin@example.com"}
        expect(response).to have_http_status(:ok)
        expect(customer.reload.identified?).to be true
      end
    end

    context "when clearing both email and phone leaves no contact" do
      it "returns 422 contact_required and does not save" do
        patch "/api/customers/#{customer.hashid}", params: {email: "", msisdn: ""}
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body["error"]).to eq("contact_required")
        expect(customer.reload.email).to be_present
      end
    end
  end
end
