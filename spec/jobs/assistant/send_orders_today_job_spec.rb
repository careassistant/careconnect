# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe SendOrdersTodayJob, type: :job do
    def capture_broadcast
      captured = []
      allow(ChatChannel).to receive(:broadcast_to) { |_tenant, data| captured << data }
      yield
      captured.last
    end

    describe "#perform" do
      context "when no orders exist today" do
        it "broadcasts to the current tenant with an empty orders list" do
          payload = capture_broadcast { described_class.new.perform }

          expect(payload).to have_key(:orders)
          expect(payload[:orders]).to be_empty
        end
      end

      context "when orders exist today" do
        let!(:customer) { create(:customer_record) }
        let!(:attendant) { create(:provider_profile) }
        let!(:order) do
          create(:commerce_order, :pending, :with_service_item, customer: customer, attendant: attendant)
        end

        it "broadcasts an orders list containing the order's id" do
          payload = capture_broadcast { described_class.new.perform }

          expect(payload[:orders]).not_to be_empty
          expect(payload[:orders].first).to have_key("id")
        end

        it "does not include a 'code' key in the order payload" do
          payload = capture_broadcast { described_class.new.perform }

          expect(payload[:orders].first).not_to have_key("code")
        end

        it "includes expected order fields in the broadcast payload" do
          payload = capture_broadcast { described_class.new.perform }

          order_payload = payload[:orders].first
          aggregate_failures do
            expect(order_payload).to have_key("id")
            expect(order_payload).to have_key("receipt_number")
            expect(order_payload).to have_key("status")
            expect(order_payload).to have_key("total")
            expect(order_payload).to have_key("created_at")
            expect(order_payload).to have_key("completed_at")
            expect(order_payload).to have_key("cancelled_at")
            expect(order_payload).to have_key("customer")
            expect(order_payload).to have_key("attendant")
          end
        end
      end
    end

    describe "#query_orders_today" do
      subject(:job) { described_class.new }

      let!(:customer) { create(:customer_record) }
      let!(:attendant) { create(:provider_profile) }
      let!(:order_a) do
        create(:commerce_order, :pending, :with_service_item, customer: customer, attendant: attendant)
      end
      let!(:order_b) do
        create(:commerce_order, :pending, :with_service_item, customer: customer, attendant: attendant)
      end

      context "when filter_order_ids is empty" do
        it "returns all orders created today" do
          result = job.query_orders_today([])
          expect(result).to include(order_a, order_b)
        end
      end

      context "when filter_order_ids is provided" do
        it "returns only the matching orders" do
          result = job.query_orders_today([order_a.id])
          expect(result).to include(order_a)
          expect(result).not_to include(order_b)
        end
      end
    end

    describe "enqueueing" do
      it "can be enqueued without arguments" do
        expect { described_class.perform_later }.to have_enqueued_job(described_class)
      end

      it "can be enqueued with filter_order_ids" do
        expect do
          described_class.perform_later([1, 2, 3])
        end.to have_enqueued_job(described_class).with([1, 2, 3])
      end
    end
  end
end
