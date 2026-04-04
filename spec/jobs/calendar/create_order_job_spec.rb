# frozen_string_literal: true

require "rails_helper"

module Calendar
  RSpec.describe CreateOrderJob, type: :job do
    let!(:account) { create(:account) }
    let!(:customer) { create(:customer_record) }
    let!(:provider) { create(:provider_profile) }
    let!(:catalog_service) { create(:catalog_service, name: "Deep Tissue Massage") }

    let!(:booking) do
      create(
        :calendar_event,
        :queued_customer,
        customer: customer,
        to_owner: provider
      )
    end

    before do
      Current.account = account
      allow(Catalog::Service).to receive(:hybrid_search)
        .with(booking.title)
        .and_return([catalog_service])
      allow(Assistant::SendOrdersTodayJob).to receive(:perform_now)
    end

    describe "#perform" do
      context "with a valid booking and matching catalog service" do
        it "creates a Commerce::Order" do
          expect { described_class.new.perform(event_booking_id: booking.id) }
            .to change(Commerce::Order, :count).by(1)
        end

        it "sets created_by to the booking event" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.created_by).to eq(booking)
        end

        it "sets the customer from the booking" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.customer).to eq(customer)
        end

        it "sets the attendant from the booking owner" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.attendant).to eq(provider)
        end

        it "transitions the order to in_progress" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.status).to eq("in_progress")
        end

        it "creates exactly one service line item" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.line_items.count).to eq(1)
        end

        it "sets the line item description from the catalog service name" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.line_items.first.description).to eq("Deep Tissue Massage")
        end

        it "sets the line item unit_price from the catalog service" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.line_items.first.unit_price).to eq(catalog_service.price)
        end

        it "sets the line item quantity to 1" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.line_items.first.unit_qty).to eq(1)
        end

        it "links the catalog_item on the line item to the matched service" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Commerce::Order.last.line_items.first.catalog_item).to eq(catalog_service)
        end

        it "calls broadcast_now_order_today with the new order id" do
          described_class.new.perform(event_booking_id: booking.id)
          expect(Assistant::SendOrdersTodayJob).to have_received(:perform_now)
            .with([Commerce::Order.last.id])
        end
      end

      context "when the booking does not exist" do
        it "raises ActiveRecord::RecordNotFound" do
          expect { described_class.new.perform(event_booking_id: -1) }
            .to raise_error(ActiveRecord::RecordNotFound)
        end

        it "does not create any orders" do
          expect do
            described_class.new.perform(event_booking_id: -1)
          rescue ActiveRecord::RecordNotFound
            nil
          end.not_to change(Commerce::Order, :count)
        end
      end

      context "when no catalog service matches the booking title" do
        before do
          allow(Catalog::Service).to receive(:hybrid_search)
            .with(booking.title)
            .and_return([])
        end

        it "raises NoMethodError because catalog_service is nil" do
          expect { described_class.new.perform(event_booking_id: booking.id) }
            .to raise_error(NoMethodError)
        end

        it "leaves an orphaned Commerce::Order (no wrapping transaction)" do
          expect do
            described_class.new.perform(event_booking_id: booking.id)
          rescue NoMethodError
            nil
          end.to change(Commerce::Order, :count).by(1)
        end
      end
    end

    describe "enqueueing" do
      it "can be enqueued with event_booking_id" do
        expect do
          described_class.perform_later(event_booking_id: booking.id)
        end.to have_enqueued_job(described_class).with(event_booking_id: booking.id)
      end
    end
  end
end
