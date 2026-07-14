# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::Event do
  describe "#to_string_hash_chat" do
    subject(:hash) { event.to_string_hash_chat }

    let(:carl) { create(:customer_record, name: "Carl Booking") }
    let(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:starts_at) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 10) }
    let(:event) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: starts_at) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "includes a schedule key matching Event#schedule" do
      expect(hash.keys).to include("schedule")
      expect(hash["schedule"]).to eq(event.schedule)
    end

    it "still includes the pre-existing queue_status and customer_code keys" do
      expect(hash.keys).to include("queue_status", "customer_code")
    end
  end
end
