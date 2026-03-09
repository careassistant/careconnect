# frozen_string_literal: true

require "rails_helper"

RSpec.describe Customer::ChatAgent::Tools::Find, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when no search criteria are provided" do
      it "returns an error message" do
        result = tool.execute
        expect(result).to include("Please select the search criteria")
      end
    end

    context "when searching by code" do
      let!(:customer) { create(:customer_record) }

      it "returns the matching record" do
        result = tool.execute(code: customer.code)
        expect(result).to include("Success")
        expect(result).to include(customer.code)
      end

      it "returns failure for non-existent code" do
        result = tool.execute(code: "CZZZZ")
        expect(result).to include("Failure")
      end
    end

    context "when searching by name" do
      let!(:customer) { create(:customer_record, name: "Unique Test Customer Name") }

      it "returns matching records" do
        result = tool.execute(name: "Unique Test Customer Name")
        expect(result).to include("Success")
      end
    end

    context "when multiple records exist" do
      before { create_list(:customer_record, 3) }

      it "returns the matching record by code" do
        found = Customer::Record.first

        result = tool.execute(code: found.code)
        expect(result).to include(found.code)
      end
    end
  end

  describe "#customers_output" do
    context "when no records match" do
      it "returns a failure message" do
        result = tool.customers_output(Customer::Record.none, "test")
        expect(result).to include("Failure")
        expect(result).to include("No matching")
      end
    end

    context "when records match" do
      let!(:customer) { create(:customer_record) }

      it "returns success with record data" do
        result = tool.customers_output(Customer::Record.browse.where(id: customer.id), "")
        expect(result).to include("Success")
      end
    end
  end

  describe "#search_customers_by_date" do
    context "when searching by birth_date" do
      let!(:customer) { create(:customer_record, birth_date: "1990-05-15") }

      it "returns matching records" do
        result = tool.search_customers_by_date(birth_date: "1990-05-15")
        expect(result).to include(customer)
      end

      it "returns empty for non-matching date" do
        result = tool.search_customers_by_date(birth_date: "2099-12-31")
        expect(result).to be_empty
      end

      it "matches year-only when month=1 and day=1" do
        other = create(:customer_record, birth_date: "1990-07-20")

        result = tool.search_customers_by_date(birth_date: "1990-01-01")
        expect(result).to include(customer, other)
      end

      it "matches month-only when day=1" do
        other = create(:customer_record, birth_date: "1990-05-20")

        result = tool.search_customers_by_date(birth_date: "1990-05-01")
        expect(result).to include(customer, other)
      end
    end

    context "when searching by created_at with date range" do
      let!(:customer) { create(:customer_record) }

      it "returns records within a closed date range" do
        range = {
          "date_start" => (Time.zone.today - 1.day).iso8601,
          "date_end" => (Time.zone.today + 1.day).iso8601
        }

        result = tool.search_customers_by_date(created_at: range)
        expect(result).to include(customer)
      end

      it "excludes records outside the range" do
        range = {
          "date_start" => (Time.zone.today + 10.days).iso8601,
          "date_end" => (Time.zone.today + 11.days).iso8601
        }

        result = tool.search_customers_by_date(created_at: range)
        expect(result).not_to include(customer)
      end
    end
  end
end
