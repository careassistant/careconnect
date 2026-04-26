# frozen_string_literal: true

require "rails_helper"

RSpec.describe Customer::ChatAgent::Tools::Create, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when valid attributes are provided" do
      let(:params) do
        {
          name: "John Doe",
          birth_date: "1990-01-01",
          phone: "+639471399977",
          address: "123 Main Street, Manila"
        }
      end

      it "creates a new customer record" do
        expect { tool.execute(**params) }.to change(Customer::Record, :count).by(1)
      end

      it "returns a success message" do
        result = tool.execute(**params)
        expect(result).to include("Success")
      end

      it "sets the name on the record" do
        tool.execute(**params)
        customer = Customer::Record.last
        expect(customer.full_name).to eq("John Doe")
      end

      it "sets the birth_date on the record" do
        tool.execute(**params)
        customer = Customer::Record.last
        expect(customer.birth_date).to eq(Date.parse("1990-01-01"))
      end

      it "sets the phone number on the record" do
        tool.execute(**params)
        customer = Customer::Record.last
        expect(customer.msisdn).to eq("+639471399977")
      end

      it "sets the address on the record" do
        tool.execute(**params)
        customer = Customer::Record.last
        expect(customer.address_line_1).to be_present
      end

      it "creates an activity record", :public_activity do
        expect { tool.execute(**params) }
          .to change(PublicActivity::Activity, :count).by(1)
      end
    end

    context "when email is provided" do
      let(:params) do
        {
          name: "Jane Doe",
          birth_date: "1985-06-15",
          phone: "+639471399977",
          address: "456 Elm Street",
          email: "jane@example.com"
        }
      end

      it "sets the email on the record" do
        tool.execute(**params)
        customer = Customer::Record.last
        expect(customer.email).to eq("jane@example.com")
      end
    end

    context "when name is blank" do
      let(:params) do
        {
          name: "",
          birth_date: "1990-01-01",
          phone: "+639471399977",
          address: "123 Main Street"
        }
      end

      it "does not create a record" do
        expect { tool.execute(**params) }.not_to change(Customer::Record, :count)
      end

      it "returns a failure message" do
        result = tool.execute(**params)
        expect(result).to include("Failure")
      end

      it "returns status 'unfulfilled' (not 'done')" do
        result  = tool.execute(**params)
        content = result.is_a?(RubyLLM::Tool::Halt) ? result.content : result
        payload = JSON.parse(content)
        expect(payload["status"]).to eq("unfulfilled")
        expect(payload["message"]).to start_with("Failure:")
      end
    end

    context "when only name is provided" do
      let(:params) { {name: "Solo Customer"} }

      it "creates a record without other fields" do
        expect { tool.execute(**params) }.to change(Customer::Record, :count).by(1)
      end
    end
  end
end
