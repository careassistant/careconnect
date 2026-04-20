# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::ChatAgent::Tools::Find, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when no search criteria are provided" do
      context "when a provider has working hours scheduled for today" do
        let!(:profile_today) do
          create(:provider_profile, :without_default_working_hours).tap do |p|
            create(:calendar_working_hour, owner: p, wday: Time.zone.now.wday)
          end
        end

        let!(:profile_no_hours) { create(:provider_profile, :without_default_working_hours) }

        it "returns the provider scheduled today" do
          result = tool.execute
          expect(result).to include("Success")
          expect(result).to include(profile_today.code)
        end

        it "does not return providers with no working hours for today" do
          result = tool.execute
          expect(result).not_to include(profile_no_hours.code)
        end
      end

      context "when no providers have working hours for today" do
        it "returns a failure message" do
          result = tool.execute
          expect(result).to include("Failure")
        end
      end
    end

    context "when searching by code" do
      let!(:profile) { create(:provider_profile) }

      it "returns the matching profile" do
        result = tool.execute(code: profile.code)
        expect(result).to include("Success")
        expect(result).to include(profile.code)
      end

      it "returns failure for non-existent code" do
        result = tool.execute(code: "PZZZZ")
        expect(result).to include("Failure")
      end
    end

    context "when searching by name" do
      let!(:profile) { create(:provider_profile, name: "Unique Test Provider Name") }

      it "returns matching profiles" do
        result = tool.execute(name: "Unique Test Provider Name")
        expect(result).to include("Success")
      end
    end

    context "when multiple profiles exist" do
      before { create_list(:provider_profile, 3) }

      it "returns the matching profile by code" do
        found = Provider::Profile.first

        result = tool.execute(code: found.code)
        expect(result).to include(found.code)
      end
    end
  end

  describe "#profiles_output" do
    context "when no profiles match" do
      it "returns a failure message" do
        result = tool.profiles_output(Provider::Profile.none, "test")
        expect(result).to include("Failure")
        expect(result).to include("No matching")
      end
    end

    context "when profiles match" do
      let!(:profile) { create(:provider_profile) }

      it "returns success with profile data" do
        result = tool.profiles_output(Provider::Profile.browse.where(id: profile.id), "")
        expect(result).to include("Success")
      end
    end
  end

  describe "#search_profiles_by_date" do
    context "when searching by birth_date" do
      let!(:profile) { create(:provider_profile, birth_date: "1990-05-15") }

      it "returns matching profiles" do
        result = tool.search_profiles_by_date(birth_date: "1990-05-15")
        expect(result).to include(profile)
      end

      it "returns empty for non-matching date" do
        result = tool.search_profiles_by_date(birth_date: "2099-12-31")
        expect(result).to be_empty
      end

      it "matches year-only when month=1 and day=1" do
        other = create(:provider_profile, birth_date: "1990-07-20")

        result = tool.search_profiles_by_date(birth_date: "1990-01-01")
        expect(result).to include(profile, other)
      end

      it "matches month-only when day=1" do
        other = create(:provider_profile, birth_date: "1990-05-20")

        result = tool.search_profiles_by_date(birth_date: "1990-05-01")
        expect(result).to include(profile, other)
      end
    end

    context "when searching by created_at with date range" do
      let!(:profile) { create(:provider_profile) }

      it "returns profiles within a closed date range" do
        range = {
          "date_start" => (Time.zone.today - 1.day).iso8601,
          "date_end" => (Time.zone.today + 1.day).iso8601
        }

        result = tool.search_profiles_by_date(created_at: range)
        expect(result).to include(profile)
      end

      it "excludes profiles outside the range" do
        range = {
          "date_start" => (Time.zone.today + 10.days).iso8601,
          "date_end" => (Time.zone.today + 11.days).iso8601
        }

        result = tool.search_profiles_by_date(created_at: range)
        expect(result).not_to include(profile)
      end
    end
  end
end
