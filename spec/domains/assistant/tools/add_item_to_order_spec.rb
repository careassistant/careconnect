# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Tools::AddItemToOrder do
  describe "metadata" do
    it { expect(described_class.read?).to be false }
    it { expect(described_class.write?).to be true }
    it { expect(described_class.trusted?).to be true }
  end

  describe "cashier guard" do
    it { expect(described_class.cashier_required?).to be true }

    it "returns no_cashier when Current.cashier is nil" do
      Current.cashier = nil
      result = described_class.new.call(order_code: "O-XXX")
      expect(result).to eq({error: :no_cashier})
    ensure
      Current.reset
    end
  end

  describe "#execute" do
    let!(:john)   { create(:customer_record, name: "John Active") }
    let!(:alice)  { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:gel)    { create(:catalog_product, code: "PRD-GEL", name: "Hair Gel", price: Money.new(1500)) }
    let!(:order) do
      queued = Calendar::Event.new(customer: john, owner: alice, starts_at: Time.current)
      queued.queue_with_details(title: Customer.t(:appointment, name: john.full_name))
      queued.save!(context: :queue)
      Assistant::SessionOrchestrator.start_from_queue!(
        event: queued, provider: alice, services: [haircut]
      )[:order]
    end

    def run(**kwargs)
      described_class.new.execute(**kwargs)
    end

    it "returns not_found for an unknown order_code" do
      result = run(order_code: "O-INVALID")
      expect(result).to include(error: "not_found")
    end

    it "returns order_not_modifiable for a completed order" do
      order.update_columns(status: "completed")
      result = run(order_code: order.hashid, service_codes: ["HAIRCUT"])
      expect(result).to include(error: "order_not_modifiable")
    end

    it "returns no_items when both arrays are empty" do
      result = run(order_code: order.hashid)
      expect(result).to include(error: "no_items")
    end

    it "returns service_not_found for an unknown service code" do
      result = run(order_code: order.hashid, service_codes: ["NOSUCH"])
      expect(result).to include(error: "service_not_found", codes: ["NOSUCH"])
    end

    it "returns product_not_found for an unknown product code" do
      result = run(order_code: order.hashid, product_codes: ["NOSUCH"])
      expect(result).to include(error: "product_not_found", codes: ["NOSUCH"])
    end

    it "adds a service to the order" do
      facial = create(:catalog_service, code: "FACIAL", name: "Facial")
      expect {
        run(order_code: order.hashid, service_codes: ["FACIAL"])
      }.to change { order.reload.line_items.count }.by(1)
      expect(order.line_items.find_by(catalog_item: facial).unit_qty).to eq(1)
    end

    it "adds a product to the order" do
      expect {
        run(order_code: order.hashid, product_codes: ["PRD-GEL"])
      }.to change { order.reload.line_items.count }.by(1)
      expect(order.line_items.find_by(catalog_item: gel).unit_qty).to eq(1)
    end

    it "respects unit_qty" do
      run(order_code: order.hashid, product_codes: ["PRD-GEL"], unit_qty: 3)
      expect(order.reload.line_items.find_by(catalog_item: gel).unit_qty).to eq(3)
    end

    it "adds a service and a product in one call" do
      facial = create(:catalog_service, code: "FACIAL", name: "Facial")
      expect {
        run(order_code: order.hashid, service_codes: ["FACIAL"], product_codes: ["PRD-GEL"])
      }.to change { order.reload.line_items.count }.by(2)
    end

    it "returns order_code, added items summary, and updated total_cents" do
      result = run(order_code: order.hashid, product_codes: ["PRD-GEL"], unit_qty: 2)
      expect(result[:order_code]).to eq(order.hashid)
      expect(result[:added]).to contain_exactly(
        hash_including(name: "Hair Gel", qty: 2)
      )
      expect(result[:total_cents]).to be > 0
    end
  end
end
