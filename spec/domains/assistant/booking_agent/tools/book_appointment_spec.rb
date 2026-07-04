# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BookingAgent::Tools::BookAppointment do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Booking") }
    let!(:alice) { create(:provider_profile, :without_default_working_hours, name: "Alice Cruz") }
    let(:monday) { Date.current.next_occurring(:monday) }
    let(:starts_at) { monday.in_time_zone.change(hour: 10) }

    before do
      create(:calendar_working_hour, owner: alice, wday: Calendar::WDAY[:mon], opening: 9, closing: 17, slots: 1)
    end

    it "creates a tentative Calendar::Event for the customer+provider" do
      expect do
        described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created.customer).to eq(carl)
      expect(created.owner).to eq(alice)
      expect(created).to be_status_tentative
    end

    it "returns booking_code, customer_code, provider_code, starts_at, ends_at, summary" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)

      expect(result[:booking_code]).to be_present
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:provider_code]).to eq(alice.code)
      expect(result[:starts_at]).to eq(starts_at.iso8601)
      expect(result[:ends_at]).to eq((starts_at + 1.hour).iso8601)
      expect(result[:summary]).to match(/Carl Booking/).and match(/Alice Cruz/)
    end

    it "accepts duration_minutes and computes ends_at accordingly" do
      result = described_class.new.execute(
        customer_code: carl.code,
        provider_code: alice.code,
        starts_at: starts_at.iso8601,
        duration_minutes: 30
      )

      expect(result[:ends_at]).to eq((starts_at + 30.minutes).iso8601)
    end

    it "returns not_found for unknown customer_code" do
      result = described_class.new.execute(customer_code: "CZZZZZ", provider_code: alice.code, starts_at: starts_at.iso8601)
      expect(result).to include(error: "not_found")
    end

    it "returns provider_not_found for unknown provider_code" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: "PZZZZZ", starts_at: starts_at.iso8601)
      expect(result).to include(error: "provider_not_found")
    end

    it "returns invalid_datetime for an unparseable starts_at" do
      result = described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: "not a date")
      expect(result).to include(error: "invalid_datetime")
    end

    it "returns a structured invalid error when the slot is at capacity" do
      described_class.new.execute(customer_code: carl.code, provider_code: alice.code, starts_at: starts_at.iso8601)
      other = create(:customer_record, name: "Dee Other")

      result = described_class.new.execute(customer_code: other.code, provider_code: alice.code, starts_at: starts_at.iso8601)

      expect(result[:error]).to eq("invalid")
      expect(result[:message]).to be_present
    end
  end
end
