# frozen_string_literal: true

require "rails_helper"

# BUG: Calendar::CompleteOrderJob#perform calls `completed_order` but the only
# method defined on the job is `create_order_from_booking`. Every call to
# #perform therefore raises NoMethodError.
#
# Expected fix: rename `create_order_from_booking` → `completed_order`,
# OR change `perform` to call `create_order_from_booking`.
#
# The happy-path `#perform` tests below are marked pending until the bug is
# resolved. The `#create_order_from_booking` direct-call tests run today and
# verify the underlying method works correctly.

module Calendar
  RSpec.describe CompleteOrderJob, type: :job do
    let!(:account) { create(:account) }
    let!(:customer) { create(:customer_record) }
    let!(:provider) { create(:provider_profile) }

    let!(:booking) do
      create(
        :calendar_event,
        :queued_customer,
        customer: customer,
        to_owner: provider
      )
    end

    # Build the order as a draft with a service item, then bypass validations to
    # reach in_progress — we are testing the job, not the state machine here.
    let!(:order) do
      o = create(:commerce_order, :with_service_item, customer: customer, attendant: provider, created_by: booking)
      o.update_column(:status, "in_progress")
      o
    end

    before { Current.account = account }

    # -------------------------------------------------------------------------
    # Current broken behaviour — these verify the bug is present.
    # Remove this context once the bug is fixed.
    # -------------------------------------------------------------------------
    describe "#perform (current broken behaviour)" do
      # Ruby raises NameError (a subclass check is enough — NameError < StandardError,
      # NoMethodError < NameError). The actual class raised is NameError because Ruby
      # cannot determine whether `completed_order` is a missing method or an uninitialized
      # local variable at parse time.
      it "raises NameError because `completed_order` is not defined" do
        expect { described_class.new.perform(event_booking_id: booking.id) }
          .to raise_error(NameError, /completed_order/)
      end

      it "does not transition the order to completed before raising" do
        begin
          described_class.new.perform(event_booking_id: booking.id)
        rescue NameError
          nil
        end
        expect(order.reload.status).not_to eq("completed")
      end
    end

    # -------------------------------------------------------------------------
    # Happy path — pending until the method-name bug is fixed.
    # -------------------------------------------------------------------------
    describe "#perform (after bug fix)",
      pending: "BUG: completed_order is not defined — see top-of-file comment" do
      before { allow(Assistant::SendOrdersTodayJob).to receive(:perform_now) }

      it "finds the booking by event_booking_id" do
        # If booking were not found the job would raise RecordNotFound before reaching this.
        expect { described_class.new.perform(event_booking_id: booking.id) }
          .not_to raise_error
      end

      it "transitions the order to completed" do
        expect { described_class.new.perform(event_booking_id: booking.id) }
          .to change { order.reload.status }.from("in_progress").to("completed")
      end

      it "broadcasts via Assistant::SendOrdersTodayJob with the order id" do
        described_class.new.perform(event_booking_id: booking.id)
        expect(Assistant::SendOrdersTodayJob).to have_received(:perform_now).with([order.id])
      end
    end

    # -------------------------------------------------------------------------
    # Booking not found
    # -------------------------------------------------------------------------
    describe "#perform when booking does not exist" do
      it "raises ActiveRecord::RecordNotFound" do
        expect { described_class.new.perform(event_booking_id: -1) }
          .to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    # -------------------------------------------------------------------------
    # Order not found for booking
    # -------------------------------------------------------------------------
    describe "#perform when no order is associated with the booking" do
      before { order.destroy! }

      it "raises ActiveRecord::RecordNotFound" do
        expect { described_class.new.perform(event_booking_id: booking.id) }
          .to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    # -------------------------------------------------------------------------
    # #create_order_from_booking — unit tests for the named method itself.
    # These exercise the real method today (independent of the perform bug).
    # -------------------------------------------------------------------------
    describe "#create_order_from_booking" do
      subject(:job) { described_class.new }

      before do
        job.instance_variable_set(:@booking, booking)
        job.instance_variable_set(:@order, order)
        # Stub invoice issuance — tested separately in the integration context below.
        allow_any_instance_of(Commerce::Order).to receive(:on_completed)
        allow(Assistant::SendOrdersTodayJob).to receive(:perform_now)
      end

      it "transitions the order to completed" do
        expect { job.create_order_from_booking }
          .to change { order.reload.status }.from("in_progress").to("completed")
      end

      it "calls broadcast_now_order_today with the order id" do
        job.create_order_from_booking
        expect(Assistant::SendOrdersTodayJob).to have_received(:perform_now).with([order.id])
      end
    end

    # -------------------------------------------------------------------------
    # #create_order_from_booking integration — full on_completed callback chain,
    # no stubs. This proves invoice issuance fires correctly end-to-end.
    # -------------------------------------------------------------------------
    describe "#create_order_from_booking (integration — full callback chain)" do
      subject(:job) { described_class.new }

      before do
        job.instance_variable_set(:@booking, booking)
        job.instance_variable_set(:@order, order)
        allow(Assistant::SendOrdersTodayJob).to receive(:perform_now)
      end

      it "issues an invoice when the order completes" do
        expect { job.create_order_from_booking }
          .to change(Commerce::Invoice, :count).by(1)
      end
    end

    # -------------------------------------------------------------------------
    # Enqueueing
    # -------------------------------------------------------------------------
    describe "enqueueing" do
      it "can be enqueued with event_booking_id" do
        expect do
          described_class.perform_later(event_booking_id: booking.id)
        end.to have_enqueued_job(described_class).with(event_booking_id: booking.id)
      end
    end
  end
end
