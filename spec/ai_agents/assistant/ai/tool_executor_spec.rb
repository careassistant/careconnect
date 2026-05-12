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

  describe "#find_customer" do
    it "returns matching records when name matches" do
      target = create(:customer_record, name: "Juan Dela Cruz")
      _other = create(:customer_record, name: "Maria Santos")

      result = described_class.run(:find_customer, query: "juan")
      expect(result.ok?).to be true
      expect(result.payload).to include(target)
    end

    it "returns an empty array when nothing matches" do
      result = described_class.run(:find_customer, query: "no-such-customer-xyz")
      expect(result.ok?).to be true
      expect(result.payload).to be_empty
    end
  end

  describe "#update_customer" do
    it "updates the named customer attribute" do
      customer = create(:customer_record, name: "Juan", email: "old@example.com")
      result   = described_class.run(:update_customer,
        code:  customer.code,
        email: "new@example.com"
      )
      expect(result.ok?).to be true
      expect(customer.reload.email).to eq("new@example.com")
    end

    it "returns Result(ok: false) when no customer matches the code" do
      result = described_class.run(:update_customer, code: "C-DOESNOTEXIST", email: "x@y.com")
      expect(result.ok?).to be false
    end
  end

  describe "#add_order_item" do
    let(:customer) { create(:customer_record, name: "Juan") }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
    let(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider) }

    it "delegates to OrderEditor.add!" do
      result = described_class.run(:add_order_item, order: order, catalog_item: service, quantity: 1)
      expect(result.ok?).to be true
      expect(result.payload[:item]).to be_persisted
      expect(result.payload[:item].description).to eq("Haircut")
    end
  end

  describe "#remove_order_item" do
    let(:customer) { create(:customer_record, name: "Juan") }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
    let(:order)    { Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft) }
    let(:item)     { Assistant::AI::OrderEditor.add!(order: order, catalog_item: service, quantity: 1)[:item] }

    it "delegates to OrderEditor.remove!" do
      item  # build it
      expect {
        described_class.run(:remove_order_item, order_item: item)
      }.to change(Commerce::OrderItem, :count).by(-1)
    end
  end

  describe "#enqueue_customer" do
    let(:customer) { create(:customer_record, name: "Juan Dela Cruz") }
    let(:provider) { create(:provider_profile) }

    it "delegates to Calendar::Event.enqueue! and returns the event" do
      result = described_class.run(:enqueue_customer, customer: customer, provider: provider)
      expect(result.ok?).to be true
      expect(result.payload).to be_a(Calendar::Event)
      expect(result.payload).to be_status_upcoming
      expect(result.payload.customer).to eq(customer)
    end
  end

  describe "#finish_session" do
    let(:customer) { create(:customer_record) }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }

    let!(:result) do
      Assistant::AI::SessionOrchestrator.start!(customer: customer, provider: provider, services: [service])
    end

    it "delegates to SessionOrchestrator.finish! and returns the payload" do
      action_result = described_class.run(:finish_session, event: result[:event])
      expect(action_result.ok?).to be true
      expect(action_result.payload[:event]).to be_status_occured
      expect(action_result.payload[:order].status.to_s).to eq("checking_out")
    end
  end

  describe "#issue_invoice" do
    let(:customer) { create(:customer_record, name: "Juan") }
    let(:provider) { create(:provider_profile) }
    let(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
    let(:event)    { Calendar::Event.enqueue_and_start!(customer: customer, provider: provider, title: "Haircut") }
    let(:order) do
      o = Commerce::Order.create!(created_by: event, customer: customer, attendant: provider, status: :draft)
      o.line_items.create!(kind: :service, description: "Haircut", unit_price: service.price, unit_qty: 1, catalog_item: service)
      o.transition_to!(:pending)
      o.transition_to!(:confirmed)
      o.transition_to!(:in_progress)
      o.transition_to!(:checking_out)
      o
    end

    it "transitions the order to :completed (triggering invoice issuance via on_completed)" do
      order  # build it
      result = described_class.run(:issue_invoice, order: order)
      expect(result.ok?).to be true
      expect(order.reload.status.to_s).to eq("completed")
    end
  end
end
