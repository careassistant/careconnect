# frozen_string_literal: true

require "rails_helper"

RSpec.describe Customer::ChatAgent::Tools::Update, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when the record exists" do
      let!(:customer) do
        create(
          :customer_record,
          name: "Original Name",
          email: "old@example.com",
          msisdn: "+639471399977",
          birth_date: "1990-01-15"
        )
      end

      context "with valid name update" do
        it "updates the name" do
          tool.execute(code: customer.code, name: "Updated Name")
          expect(customer.reload.full_name).to eq("Updated Name")
        end

        it "returns a success message" do
          result = tool.execute(code: customer.code, name: "Updated Name")
          expect(result).to include("Success")
        end

        it "creates an activity record", :public_activity do
          expect { tool.execute(code: customer.code, name: "Updated Name") }
            .to change(PublicActivity::Activity, :count).by(1)
        end
      end

      context "with birth_date update" do
        it "updates the birth_date" do
          tool.execute(code: customer.code, birth_date: "1995-12-25")
          expect(customer.reload.birth_date).to eq(Date.parse("1995-12-25"))
        end
      end

      context "with phone update" do
        it "updates the phone number" do
          tool.execute(code: customer.code, phone: "+639999999999")
          expect(customer.reload.msisdn).to eq("+639999999999")
        end
      end

      context "with address update" do
        it "updates the address" do
          tool.execute(code: customer.code, address: "456 New Avenue, Makati")
          expect(customer.reload.address_line_1).to be_present
        end
      end

      context "with email update" do
        it "updates the email" do
          tool.execute(code: customer.code, email: "new@example.com")
          expect(customer.reload.email).to eq("new@example.com")
        end
      end

      context "with no changes (only code)" do
        it "returns a success message" do
          result = tool.execute(code: customer.code)
          expect(result).to include("Success")
        end
      end
    end

    context "when the record does not exist" do
      it "returns a failure message" do
        result = tool.execute(code: "CZZZZ")
        content = result.is_a?(RubyLLM::Tool::Halt) ? result.content : result
        expect(content).to include("Failure")
        expect(content).to include("does not exist")
      end

      it "returns status 'unfulfilled' (not 'done')" do
        result  = tool.execute(code: "CZZZZ")
        content = result.is_a?(RubyLLM::Tool::Halt) ? result.content : result
        payload = JSON.parse(content)
        expect(payload["status"]).to eq("unfulfilled")
      end
    end

    context "when validation fails" do
      let!(:customer) { create(:customer_record, name: "Original") }

      it "returns status 'unfulfilled' (not 'done')" do
        # Force a validation failure via stubbing — easier than relying on app-level validation
        # to reject a particular input shape (which may shift over time).
        allow_any_instance_of(Customer::Record).to receive(:valid?).and_return(false)
        allow_any_instance_of(Customer::Record).to receive_message_chain(:errors, :full_messages, :to_sentence)
          .and_return("is invalid")

        result  = tool.execute(code: customer.code, name: "anything")
        content = result.is_a?(RubyLLM::Tool::Halt) ? result.content : result
        payload = JSON.parse(content)
        expect(payload["status"]).to eq("unfulfilled")
        expect(payload["message"]).to start_with("Failure:")
      end
    end
  end
end
