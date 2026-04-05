# frozen_string_literal: true

require "rails_helper"

module Commerce
  RSpec.describe FinalizeOrderJob, type: :job do
    let!(:customer) { create(:customer_record) }

    # Build as draft with a service item, then bypass the state machine to reach
    # checking_out — we are testing the job, not the transition guards here.
    let!(:order) do
      o = create(:commerce_order, :with_service_item, customer: customer)
      o.update_column(:status, "checking_out")
      o
    end

    before do
      allow(Assistant::SendOrdersTodayJob).to receive(:perform_now)
    end

    # -------------------------------------------------------------------------
    # Happy path — status transition
    # -------------------------------------------------------------------------
    describe "#perform" do
      it "transitions the order from checking_out to completed" do
        expect { described_class.new.perform(order_id: order.id) }
          .to change { order.reload.status }.from("checking_out").to("completed")
      end
    end

    # -------------------------------------------------------------------------
    # on_completed integration — invoice creation
    # -------------------------------------------------------------------------
    describe "#perform (on_completed integration)" do
      it "creates an invoice when the order transitions to completed" do
        expect { described_class.new.perform(order_id: order.id) }
          .to change(Commerce::Invoice, :count).by(1)
      end
    end

    # -------------------------------------------------------------------------
    # cashier_id stamping
    # -------------------------------------------------------------------------
    describe "#perform with cashier_id" do
      let!(:cashier) { create(:commerce_cashier) }

      it "stamps the cashier on the order before completing" do
        expect { described_class.new.perform(order_id: order.id, cashier_id: cashier.id) }
          .to change { order.reload.cashier_id }.from(nil).to(cashier.id)
      end

      it "still transitions the order to completed" do
        expect { described_class.new.perform(order_id: order.id, cashier_id: cashier.id) }
          .to change { order.reload.status }.to("completed")
      end
    end

    # -------------------------------------------------------------------------
    # cashier_id omitted
    # -------------------------------------------------------------------------
    describe "#perform without cashier_id" do
      it "leaves cashier_id nil" do
        described_class.new.perform(order_id: order.id)
        expect(order.reload.cashier_id).to be_nil
      end

      it "still completes the order" do
        expect { described_class.new.perform(order_id: order.id) }
          .to change { order.reload.status }.to("completed")
      end
    end

    # -------------------------------------------------------------------------
    # Order not found
    # -------------------------------------------------------------------------
    describe "#perform when order does not exist" do
      it "raises ActiveRecord::RecordNotFound" do
        expect { described_class.new.perform(order_id: -1) }
          .to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    # -------------------------------------------------------------------------
    # Enqueueing
    # -------------------------------------------------------------------------
    describe "enqueueing" do
      it "can be enqueued with order_id" do
        expect do
          described_class.perform_later(order_id: order.id)
        end.to have_enqueued_job(described_class).with(order_id: order.id)
      end
    end
  end
end
