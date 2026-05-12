# frozen_string_literal: true

require "rails_helper"

RSpec.describe Commerce::ChatAgent::Tools::VoidOrder, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#execute" do
    context "when the order is in a non-terminal status" do
      let!(:order) do
        create(:commerce_order, :checking_out, :with_service_item).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0001")
        end
      end

      it "cancels a checking_out order" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Customer changed their mind"
          )
        end.to change { order.reload.status }.from("checking_out").to("cancelled")
      end

      it "returns a success message mentioning the receipt number" do
        result = tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "Customer changed their mind"
        )
        expect(result.content).to include("Success")
        expect(result.content).to include(order.receipt_number)
      end

      it "persists the cancellation_reason" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "Duplicate order"
        )
        expect(order.reload.cancellation_reason).to eq("Duplicate order")
      end

      it "sets cancelled_by to the chat account" do
        tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "No longer needed"
        )
        expect(order.reload.cancelled_by).to eq(account)
      end

      it "stamps cancelled_at" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Changed mind"
          )
        end.to change { order.reload.cancelled_at }.from(nil)
      end

      it "returns status done in the halt payload" do
        result = tool.execute(
          order_receipt_number: order.receipt_number,
          cancellation_reason: "Customer changed their mind"
        )
        payload = JSON.parse(result.content)
        expect(payload["status"]).to eq("done")
      end
    end

    context "when cancelling a draft order" do
      let!(:order) do
        create(:commerce_order).tap do |o|
          o.update_column(:receipt_number, "ORD-2026-0010")
        end
      end

      it "cancels successfully" do
        expect do
          tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Created by mistake"
          )
        end.to change { order.reload.status }.from("draft").to("cancelled")
      end
    end

    context "when the order is in a terminal status" do
      context "when the order is completed" do
        let!(:order) do
          create(:commerce_order, :completed).tap do |o|
            o.update_column(:receipt_number, "ORD-2026-0020")
          end
        end

        it "returns a failure message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Too late"
          )
          expect(result.content).to include("Failure")
          expect(result.content).to include("completed")
        end

        it "does not change the order status" do
          expect do
            tool.execute(
              order_receipt_number: order.receipt_number,
              cancellation_reason: "Too late"
            )
          end.not_to change { order.reload.status }
        end
      end

      context "when the order is already cancelled" do
        let!(:order) do
          create(:commerce_order, :cancelled).tap do |o|
            o.update_columns(receipt_number: "ORD-2026-0021", cancellation_reason: "Original reason")
          end
        end

        it "returns a failure message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Cancel again"
          )
          expect(result.content).to include("Failure")
          expect(result.content).to include("cancelled")
        end
      end

      context "when the order is refunded" do
        let!(:order) do
          create(:commerce_order).tap do |o|
            o.update_columns(receipt_number: "ORD-2026-0022", status: "refunded")
          end
        end

        it "returns a failure message" do
          result = tool.execute(
            order_receipt_number: order.receipt_number,
            cancellation_reason: "Refund reversal"
          )
          expect(result.content).to include("Failure")
          expect(result.content).to include("refunded")
        end
      end
    end

    context "when the order does not exist" do
      it "returns a failure message" do
        result = tool.execute(
          order_receipt_number: "ORD-0000-9999",
          cancellation_reason: "Does not matter"
        )
        expect(result.content).to include("Failure")
      end

      it "does not raise" do
        expect do
          tool.execute(
            order_receipt_number: "ORD-0000-9999",
            cancellation_reason: "Does not matter"
          )
        end.not_to raise_error
      end
    end
  end
end
