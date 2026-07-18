# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe BroadcastOnSubscribeJob, type: :job do
    let(:account) { create(:account) }

    before do
      Current.account      = account
      Current.organization = Organization.current
    end

    after { Current.reset }

    it "includes the organization currency" do
      expect_any_instance_of(described_class).to receive(:broadcast_to) do |_job, _tenant, payload|
        expect(payload[:currency]).to eq(Organization.current.currency)
      end
      described_class.new.perform
    end

    it "includes the open cashier when one exists" do
      create(:commerce_cashier, account: account)
      expect_any_instance_of(described_class).to receive(:broadcast_to) do |_job, _tenant, payload|
        expect(payload[:cashier]).to include("state" => "open")
      end
      described_class.new.perform
    end

    def capture_broadcast
      payload                                                                = nil
      allow(ChatChannel).to receive(:broadcast_to) { |_tenant, data| payload = data }
      described_class.new.perform
      payload
    end

    describe "#perform" do
      it "broadcasts to the current tenant" do
        expect(ChatChannel).to receive(:broadcast_to).with(Organization.current, anything)
        described_class.new.perform
      end

      it "broadcasts a payload with all expected top-level keys" do
        payload = capture_broadcast
        expect(payload).to include(
          :catalog_products, :catalog_services, :providers, :customers, :orders, :bookings
        )
      end
    end

    describe "#careapp_context — catalog_services" do
      let!(:available_service) { create(:catalog_service, name: "Haircut") }
      let!(:unavailable_service) { create(:catalog_service, :unavailable, name: "Closed Service") }

      it "includes available services" do
        payload = capture_broadcast
        names   = payload[:catalog_services].pluck("name")
        expect(names).to include("Haircut")
      end

      it "excludes unavailable services" do
        payload = capture_broadcast
        names   = payload[:catalog_services].pluck("name")
        expect(names).not_to include("Closed Service")
      end

      it "includes id, name, and price for each service entry" do
        payload = capture_broadcast
        entry   = payload[:catalog_services].find { |s| s["name"] == available_service.name }
        expect(entry).to include("id", "name", "price")
      end
    end

    describe "#careapp_context — catalog_products" do
      let!(:available_product) { create(:catalog_product, name: "Shampoo") }
      let!(:out_of_stock_product) { create(:catalog_product, :out_of_stock, name: "Empty Stock") }

      it "includes available products" do
        payload = capture_broadcast
        names   = payload[:catalog_products].pluck("name")
        expect(names).to include("Shampoo")
      end

      it "excludes out-of-stock products" do
        payload = capture_broadcast
        names   = payload[:catalog_products].pluck("name")
        expect(names).not_to include("Empty Stock")
      end

      it "includes id and name for each product entry" do
        payload = capture_broadcast
        entry   = payload[:catalog_products].find { |p| p["name"] == available_product.name }
        expect(entry).to include("id", "name")
      end
    end

    describe "#careapp_context — providers" do
      let!(:provider) { create(:provider_profile) }

      it "includes providers available today" do
        payload = capture_broadcast
        names   = payload[:providers].pluck("name")
        expect(names).to include(provider.name)
      end

      it "includes id and name for each provider entry" do
        payload = capture_broadcast
        entry   = payload[:providers].find { |p| p["name"] == provider.name }
        expect(entry).to include("id" => provider.code, "name" => provider.name)
      end

      it "broadcasts an empty providers list when there are none" do
        Provider::Profile.delete_all
        payload = capture_broadcast
        expect(payload[:providers]).to be_empty
      end
    end

    describe "#careapp_context — customers" do
      let!(:customer) { create(:customer_record) }
      let!(:booking) { create(:calendar_event, :queued_customer, customer: customer) }

      it "includes customers with bookings today" do
        payload = capture_broadcast
        ids     = payload[:customers].pluck("id")
        expect(ids).to include(customer.code)
      end

      it "includes id and name for each customer entry" do
        payload = capture_broadcast
        entry   = payload[:customers].find { |c| c["id"] == customer.code }
        expect(entry).to include("id" => customer.code, "name" => customer.name)
      end

      it "broadcasts an empty customers list when there are none" do
        Calendar::Event.delete_all
        Customer::Record.delete_all
        payload = capture_broadcast
        expect(payload[:customers]).to be_empty
      end
    end

    describe "#careapp_context — orders" do
      let!(:customer) { create(:customer_record) }
      let!(:order) { create(:commerce_order, :checking_out, :with_service_item, customer: customer) }

      it "includes orders from today" do
        payload         = capture_broadcast
        receipt_numbers = payload[:orders].pluck("receipt_number")
        expect(receipt_numbers).to include(order.receipt_number)
      end

      it "includes id and receipt_number for each order entry" do
        payload = capture_broadcast
        entry   = payload[:orders].find { |o| o["receipt_number"] == order.receipt_number }
        expect(entry).to include("receipt_number")
      end

      it "broadcasts an empty orders list when there are none" do
        Commerce::OrderItem.delete_all
        Commerce::Order.delete_all
        payload = capture_broadcast
        expect(payload[:orders]).to be_empty
      end
    end

    describe "#careapp_context — bookings" do
      let!(:carl) { create(:customer_record, name: "Carl Booking") }
      let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
      let!(:tentative) do
        Calendar::Event.book!(
          customer: carl,
          provider: alice,
          starts_at: Date.current.next_occurring(:monday).in_time_zone.change(hour: 10)
        )
      end

      it "includes tentative bookings" do
        payload = capture_broadcast
        ids     = payload[:bookings].pluck("event_id")
        expect(ids).to include(tentative.hashid)
      end

      it "includes id and provider info for each booking entry" do
        payload = capture_broadcast
        entry   = payload[:bookings].find { |b| b["event_id"] == tentative.hashid }
        expect(entry).to include("event_id" => tentative.hashid, "pro_code" => alice.code)
      end

      it "excludes a plain upcoming walk-in with no checkin_at" do
        create(:calendar_event, :queued_customer, customer: create(:customer_record))
        payload = capture_broadcast
        expect(payload[:bookings].size).to eq(1)
      end

      it "excludes bookings more than 90 days out" do
        far_future = Calendar::Event.new(
          customer: create(:customer_record),
          owner: Organization.current,
          starts_at: 91.days.from_now.in_time_zone.change(hour: 10),
          status: :tentative,
          title: "Far future booking"
        )
        far_future.save!(context: :create_overlapping_event)
        payload    = capture_broadcast
        ids        = payload[:bookings].pluck("event_id")
        expect(ids).not_to include(far_future.hashid)
      end

      it "broadcasts an empty bookings list when there are none" do
        Calendar::Event.delete_all
        payload = capture_broadcast
        expect(payload[:bookings]).to be_empty
      end
    end

    describe "enqueueing" do
      it "can be enqueued" do
        expect { described_class.perform_later }.to have_enqueued_job(described_class)
      end
    end
  end
end
