# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider, type: :model do
  let(:today_wday) { Time.zone.now.wday }

  def with_hours_today(provider)
    create(:calendar_working_hour, owner: provider, wday: today_wday, opening: 9, closing: 17)
    provider
  end

  describe ".available_today" do
    it "returns active providers with working hours today" do
      provider = with_hours_today(create(:provider_profile, :without_default_working_hours))

      expect(Provider.available_today).to include(provider)
    end

    it "excludes inactive providers" do
      inactive = with_hours_today(
        create(:provider_profile, :without_default_working_hours, status: :inactive)
      )

      expect(Provider.available_today).not_to include(inactive)
    end

    it "excludes active providers with no working hours today" do
      provider = create(:provider_profile, :without_default_working_hours)
      other_wday = (today_wday + 1) % 7
      create(:calendar_working_hour, owner: provider, wday: other_wday, opening: 9, closing: 17)

      expect(Provider.available_today).not_to include(provider)
    end

    it "excludes providers with no working hours at all" do
      provider = create(:provider_profile, :without_default_working_hours)

      expect(Provider.available_today).not_to include(provider)
    end

    it "excludes providers with a blocking schedule today" do
      provider = with_hours_today(create(:provider_profile, :without_default_working_hours))
      Calendar::Schedule.mark_unavailable!(provider: provider, reason: :absent, date: Date.current)

      expect(Provider.available_today).not_to include(provider)
    end
  end
end
