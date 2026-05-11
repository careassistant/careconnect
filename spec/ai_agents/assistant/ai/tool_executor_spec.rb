# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::ToolExecutor do
  describe ".run" do
    it "dispatches to a public instance method by action name" do
      klass = Class.new(described_class) do
        def ping(message:) = self.class::Result.new(ok: true, payload: "pong: #{message}")
      end
      result = klass.run(:ping, message: "hi")
      expect(result.ok?).to be true
      expect(result.payload).to eq("pong: hi")
    end

    it "wraps ActiveRecord::RecordInvalid as ok: false" do
      klass = Class.new(described_class) do
        def boom(**) = raise(ActiveRecord::RecordInvalid.new(Customer::Record.new))
      end
      result = klass.run(:boom)
      expect(result.ok?).to be false
      expect(result.error).to be_a(String)
    end

    it "wraps ActiveRecord::RecordNotFound as ok: false" do
      klass = Class.new(described_class) do
        def boom(**) = raise(ActiveRecord::RecordNotFound, "no such record")
      end
      result = klass.run(:boom)
      expect(result.ok?).to be false
    end

    it "lets non-AR exceptions bubble" do
      klass = Class.new(described_class) do
        def boom(**) = raise(ArgumentError, "bad")
      end
      expect { klass.run(:boom) }.to raise_error(ArgumentError, "bad")
    end
  end

  describe described_class::Result do
    it "ok? is true only when ok == true" do
      expect(described_class.new(ok: true).ok?).to be true
      expect(described_class.new(ok: false).ok?).to be false
      expect(described_class.new(ok: nil).ok?).to be false
    end
  end

  describe "#start_walk_in_session" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut", price: 250) }

    it "delegates to SessionOrchestrator.start! and returns Result(ok: true)" do
      result = described_class.run(:start_walk_in_session,
        customer: customer, provider: provider, services: [service])
      expect(result.ok?).to be true
      expect(result.payload[:order]).to be_persisted
      expect(result.payload[:event]).to be_persisted
      expect(result.payload[:customer]).to eq(customer)
    end

    it "wraps RecordInvalid raised by SessionOrchestrator as Result(ok: false)" do
      allow(Assistant::AI::SessionOrchestrator).to receive(:start!).and_raise(
        ActiveRecord::RecordInvalid.new(Commerce::Order.new)
      )
      result = described_class.run(:start_walk_in_session,
        customer: customer, provider: provider, services: [service])
      expect(result.ok?).to be false
      expect(result.error).to be_a(String)
    end
  end

  describe "#create_customer" do
    it "creates a Customer::Record and returns it as payload" do
      result = described_class.run(:create_customer, name: "Juan Dela Cruz")
      expect(result.ok?).to be true
      expect(result.payload).to be_a(Customer::Record)
      expect(result.payload.full_name).to eq("Juan Dela Cruz")
    end

    it "wraps RecordInvalid as Result(ok: false) when the email is invalid" do
      result = described_class.run(:create_customer, name: "Juan", email: "not-an-email")
      expect(result.ok?).to be false
      expect(result.error).to be_a(String)
    end
  end
end
