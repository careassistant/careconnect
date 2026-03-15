# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::ChatAgent::Tools::Create, type: :model do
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

      it "creates a new provider profile" do
        expect { tool.execute(**params) }.to change(Provider::Profile, :count).by(1)
      end

      it "returns a success message" do
        result = tool.execute(**params)
        expect(result).to include("Success")
      end

      it "sets the name on the profile" do
        tool.execute(**params)
        profile = Provider::Profile.last
        expect(profile.full_name).to eq("John Doe")
      end

      it "sets the birth_date on the profile" do
        tool.execute(**params)
        profile = Provider::Profile.last
        expect(profile.birth_date).to eq(Date.parse("1990-01-01"))
      end

      it "creates a phone contact" do
        tool.execute(**params)
        profile = Provider::Profile.last
        expect(profile.contacts.number).to be_present
      end

      it "creates an address contact" do
        tool.execute(**params)
        profile = Provider::Profile.last
        expect(profile.contacts.address).to be_present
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

      it "creates an email contact" do
        tool.execute(**params)
        profile = Provider::Profile.last
        expect(profile.contacts.email).to be_present
        expect(profile.working_hours).not_to be_none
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

      it "does not create a profile" do
        expect { tool.execute(**params) }.not_to change(Provider::Profile, :count)
      end

      it "returns a failure message" do
        result = tool.execute(**params)
        expect(result).to include("Failure")
      end
    end

    context "when only name is provided" do
      let(:params) { {name: "Solo Provider"} }

      it "creates a profile without contacts" do
        expect { tool.execute(**params) }.to change(Provider::Profile, :count).by(1)
      end
    end
  end
end
