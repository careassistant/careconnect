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
end
