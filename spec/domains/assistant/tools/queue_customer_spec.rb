# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::QueueCustomer do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class < RubyLLM::Tool).to be true }
  end

  describe "#execute" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    it "creates an upcoming Calendar::Event for the customer" do
      expect do
        described_class.new.execute(customer_id: carl.id)
      end.to change(Calendar::Event, :count).by(1)

      created = Calendar::Event.order(:created_at).last
      expect(created.customer).to eq(carl)
      expect(created.status.to_s).to eq("upcoming")
    end

    it "returns the customer code + queue_position + summary" do
      result = described_class.new.execute(customer_id: carl.id)
      expect(result[:customer_code]).to eq(carl.code)
      expect(result[:queue_position]).to be_a(Integer)
      expect(result[:queue_position]).to be >= 1
      expect(result[:summary]).to match(/Carl Queue/)
    end

    it "returns already_queued when the customer is already in queue" do
      described_class.new.execute(customer_id: carl.id)
      result = described_class.new.execute(customer_id: carl.id)
      expect(result).to include(error: "already_queued")
      expect(result[:queue_position]).to be_a(Integer)
    end

    it "returns not_found for unknown customer_id" do
      result = described_class.new.execute(customer_id: 0)
      expect(result).to include(error: "not_found")
    end
  end
end
