# frozen_string_literal: true

module Commerce
  module ChatAgent
    module Tools
      class FinalizeCheckout < Base
        description "Finalize the checkout for a #{Commerce::Order.model_name.human} in checking_out status. " \
                    "Completes the order and automatically issues an invoice."

        param :order_receipt_number,
          desc: "Receipt number of the order to finalize (e.g. ORD-2026-0001)",
          required: true
        param :cashier_id, desc: "ID of the cashier finalizing the order (optional)", required: false

        def execute(order_receipt_number:, cashier_id: nil)
          order = Commerce::Order.find_by!(receipt_number: order_receipt_number)
          return "Failure: Order #{order_receipt_number} is not in checking_out status" unless order.checking_out?

          Commerce::FinalizeOrderJob.perform_now(order_id: order.id, cashier_id: cashier_id)

          order.reload
          invoice = order.invoice
          <<~SUCCESS
            Success: Order #{order_receipt_number} completed.
            Invoice: #{invoice&.receipt_number}
            Total: #{invoice&.total}
          SUCCESS
        rescue ActiveRecord::RecordNotFound => e
          "Failure: #{e.message}"
        rescue => e
          {tool: name, error: e.message}
        end
      end
    end
  end
end
