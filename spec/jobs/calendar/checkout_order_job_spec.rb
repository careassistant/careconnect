# frozen_string_literal: true

require "rails_helper"

module Calendar
  RSpec.describe CheckoutOrderJob, type: :job do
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

    # Build the order as a draft with a service item, then bypass the state machine
    # to reach in_progress — we are testing the job, not the transition guards here.
    let!(:order) do
      o = create(:commerce_order, :with_service_item, customer: customer, attendant: provider, created_by: booking)
      o.update_column(:status, "in_progress")
      o
    end

    before do
      Current.account = account
      allow(Assistant::SendOrdersTodayJob).to receive(:perform_now)
    end

    # -------------------------------------------------------------------------
    # Happy path
    # -------------------------------------------------------------------------
    describe "#perform" do
      it "transitions the order from in_progress to checking_out" do
        expect { described_class.new.perform(event_booking_id: booking.id) }
          .to change { order.reload.status }.from("in_progress").to("checking_out")
      end

      it "stamps checking_out_at on the order" do
        expect { described_class.new.perform(event_booking_id: booking.id) }
          .to change { order.reload.checking_out_at }.from(nil)
      end

      it "broadcasts via Assistant::SendOrdersTodayJob with the order id" do
        described_class.new.perform(event_booking_id: booking.id)
        expect(Assistant::SendOrdersTodayJob).to have_received(:perform_now).with([order.id])
      end

      it "sets Current.account via audited_current_account" do
        expect(Audited.audit_class).to receive(:as_user).with(account).and_call_original
        described_class.new.perform(event_booking_id: booking.id)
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
