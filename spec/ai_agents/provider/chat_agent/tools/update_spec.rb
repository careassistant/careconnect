# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::ChatAgent::Tools::Update, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when the profile exists" do
      let!(:profile) { create(:provider_profile, name: "Original Name") }

      before do
        Contact::Number.create!(owner: profile, identity: "+639471399977", primary: true)
        Contact::Address.create!(owner: profile, identity: "123 Old Street", primary: true)
        Contact::Email.create!(owner: profile, identity: "old@example.com", primary: true)
      end

      context "with valid name update" do
        it "updates the name" do
          tool.execute(code: profile.code, name: "Updated Name")
          expect(profile.reload.full_name).to eq("Updated Name")
        end

        it "returns a success message" do
          result = tool.execute(code: profile.code, name: "Updated Name")
          expect(result).to include("Success")
        end

        it "creates an activity record", :public_activity do
          expect { tool.execute(code: profile.code, name: "Updated Name") }
            .to change(PublicActivity::Activity, :count).by(1)
        end
      end

      context "with birth_date update" do
        it "updates the birth_date" do
          tool.execute(code: profile.code, birth_date: "1995-12-25")
          expect(profile.reload.birth_date).to eq(Date.parse("1995-12-25"))
        end
      end

      context "with phone update" do
        it "updates the phone contact" do
          tool.execute(code: profile.code, phone: "+639999999999")
          contact = Contact::Number.find_by(owner: profile)
          expect(contact.identity).to eq("+639999999999")
        end
      end

      context "with address update" do
        it "updates the address contact" do
          tool.execute(code: profile.code, address: "456 New Avenue")
          contact = Contact::Address.find_by(owner: profile)
          expect(contact.full_address).to include("456 new avenue")
        end
      end

      context "with email update" do
        it "updates the email contact" do
          tool.execute(code: profile.code, email: "new@example.com")
          contact = Contact::Email.find_by(owner: profile)
          expect(contact.identity).to eq("new@example.com")
        end
      end

      context "with no changes (only code)" do
        it "returns a success message" do
          result = tool.execute(code: profile.code)
          expect(result).to include("Success")
        end
      end
    end

    context "when the profile does not exist" do
      it "returns a failure message" do
        result = tool.execute(code: "PZZZZ")
        expect(result).to include("Failure")
        expect(result).to include("does not exists")
      end
    end
  end
end
