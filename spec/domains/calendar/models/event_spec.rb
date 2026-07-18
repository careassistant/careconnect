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

  describe ".booking_panel" do
    let(:carl) { create(:customer_record, name: "Carl Booking") }
    let(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 10) }

    it "includes a tentative booking" do
      event = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday)
      expect(Calendar::Event.booking_panel).to include(event)
    end

    it "includes an upcoming booking that has been checked in" do
      event = create(:calendar_event, :queued_customer, customer: carl)
      event.update!(checkin_at: Time.zone.now)
      expect(Calendar::Event.booking_panel).to include(event)
    end

    it "excludes a plain upcoming booking with no checkin_at" do
      event = create(:calendar_event, :queued_customer, customer: carl)
      expect(Calendar::Event.booking_panel).not_to include(event)
    end

    it "excludes a cancelled booking" do
      event = Calendar::Event.book!(customer: carl, provider: alice, starts_at: monday)
      event.status_cancelled!
      expect(Calendar::Event.booking_panel).not_to include(event)
    end

    it "excludes an occurred session" do
      event = create(:calendar_event, :occured_session, customer: carl)
      expect(Calendar::Event.booking_panel).not_to include(event)
    end
  end

  describe "#to_string_hash_booking" do
    subject(:hash) { event.to_string_hash_booking }

    let(:carl) { create(:customer_record, name: "Carl Booking") }
    let(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:starts_at) { Date.current.next_occurring(:monday).in_time_zone.change(hour: 10) }
    let(:event) { Calendar::Event.book!(customer: carl, provider: alice, starts_at: starts_at) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "includes raw scheduling and identity keys" do
      expect(hash.keys).to include(
        "event_id", "starts_at", "ends_at", "status", "customer_full_name", "pro_full_name", "pro_code", "service"
      )
    end

    it "reports the raw enum status, not a human label" do
      expect(hash["status"]).to eq("tentative")
    end

    it "reports the provider's code and name" do
      expect(hash["pro_code"]).to eq(alice.code)
      expect(hash["pro_full_name"]).to eq("Alice Cruz")
    end

    it "omits checkin_at when absent" do
      expect(hash.keys).not_to include("checkin_at")
    end

    it "includes checkin_at once the booking is checked in" do
      event.update!(status: :upcoming, checkin_at: Time.zone.now)
      expect(event.to_string_hash_booking["checkin_at"]).to eq(event.checkin_at)
    end
  end
end
