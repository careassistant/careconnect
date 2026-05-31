# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::ListAvailableProviders do
  describe "metadata" do
    it { expect(described_class.read?).to be true }
    it { expect(described_class.write?).to be false }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:bob) { create(:provider_profile, name: "Bob Tan") }
    let!(:carl) { create(:customer_record, name: "Carl Walk-In") }

    it "returns all providers when none are in-session" do
      result = described_class.new.execute
      names  = result[:providers].map { |p| p[:full_name] }
      expect(names).to contain_exactly("Alice Cruz", "Bob Tan")
    end

    it "excludes a provider who has a status_in_session event" do
      Calendar::Event.enqueue_and_start!(
        customer: carl,
        provider: alice,
        title: Customer.t(:appointment, name: carl.full_name)
      )
      result = described_class.new.execute
      names  = result[:providers].map { |p| p[:full_name] }
      expect(names).to eq(["Bob Tan"])
    end

    it "returns no_providers_available when all providers are in session" do
      other_customer = create(:customer_record, name: "Maria Other")
      Calendar::Event.enqueue_and_start!(
        customer: carl,
        provider: alice,
        title: Customer.t(:appointment, name: carl.full_name)
      )
      Calendar::Event.enqueue_and_start!(
        customer: other_customer,
        provider: bob,
        title: Customer.t(:appointment, name: other_customer.full_name)
      )
      result         = described_class.new.execute
      expect(result).to include(error: "no_providers_available")
    end

    it "returns id, code, full_name for each provider" do
      result = described_class.new.execute
      first  = result[:providers].first
      expect(first.keys).to contain_exactly(:id, :code, :full_name)
    end

    it "omits providers marked unavailable today" do
      available   = create(:provider_profile, name: "Free Pro")
      unavailable = create(:provider_profile, name: "Out Pro")
      Calendar::Schedule.mark_unavailable!(provider: unavailable, reason: :sick, date: Date.current)

      ids = described_class.new.execute[:providers].to_a.map { |p| p[:id] }
      expect(ids).to include(available.id)
      expect(ids).not_to include(unavailable.id)
    end
  end
end
