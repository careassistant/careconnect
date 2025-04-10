# frozen_string_literal: true

require "rails_helper"

module Provider
  RSpec.describe AdministrationAgent, type: :agent do
    subject(:agent) { described_class.new }
    let(:assistant) { agent.assistant }

    around(:each, :april_8_2025) do |example|
      travel_to(Time.zone.parse("April 8 2025 9am")) do
        example.run
      end
    end

    describe "#query_string_fields" do
      it "returns a sentence of query string fields" do
        expect(agent.query_string_fields).to eq("Profile code, Name, Birthday, and Mobile number")
      end
    end

    describe "#manage_string_fields" do
      it "returns a sentence of manage string fields" do
        expect(agent.manage_string_fields).to eq("Name, Birthday, Mobile number, and Address")
      end
    end

    describe "#instructions" do
      it "returns the correct instructions" do
        expect(agent.instructions).to include("You are an AI #{Profile.t(:term)} Administration Assistant")
      end
    end

    describe "#instructions_profile_crud" do
      it "returns the correct profile CRUD instructions" do
        expect(agent.instructions_profile_crud).to include("Creating a new")
      end
    end

    context "deepseek", :deepseek, :april_8_2025, type: :llm_chat, vcr: {tag: :rerecord, match_requests_on: %i[method uri]} do
      let!(:account) { create(:account) }
      let!(:org) { account.organizations.first }

      describe "Creating new profile record procedure" do
        context "when adding a new profile" do
          let(:pro) { build(:provider_profile) }

          it "create a new profile" do
            expect do
              llm_chat("create new profile #{pro.full_name}")
              llm_chat("1980-11-29, malolos bulacan, 09471390099")
              llm_chat("save")
            end.to change(Provider::Profile, :count).by(1)
              .and change(Contact::Number, :count).by(1)
              .and change(Contact::Address, :count).by(1)
          end
        end
      end
    end
  end
end
