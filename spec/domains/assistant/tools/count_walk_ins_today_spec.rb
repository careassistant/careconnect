# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::CountWalkInsToday do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:customer) { create(:customer_record, name: "Carl Walk-In") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }

    def start_session(at:)
      queued = Calendar::Event.new(
        customer: customer,
        owner: Organization.current,
        starts_at: Time.zone.now
      )
      queued.queue_with_details(title: Customer.t(:appointment, name: customer.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )
      queued.update_columns(starts_at: at)
    end

    it "returns zero when no sessions started today" do
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
      expect(result[:hour_breakdown]).to eq({})
      expect(result[:recorded_at]).to be_present
    end

    it "counts an :in_session event started today" do
      start_session(at: 1.hour.ago)
      result = described_class.new.execute
      expect(result[:today]).to eq(1)
    end

    it "groups by hour in hour_breakdown" do
      target   = Time.zone.now.change(hour: 10, min: 30)
      start_session(at: target)
      hour_key = "10-11"
      result   = described_class.new.execute
      expect(result[:hour_breakdown][hour_key]).to eq(1)
    end

    it "does NOT count :upcoming events" do
      Calendar::Event.create!(
        customer: customer,
        owner: Organization.current,
        status: :upcoming,
        starts_at: 1.hour.ago
      )
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
    end

    it "does NOT count yesterday's events" do
      start_session(at: Time.zone.now)
      Calendar::Event.last.update_columns(starts_at: 25.hours.ago)
      result = described_class.new.execute
      expect(result[:today]).to eq(0)
    end
  end
end
