# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class FinalizeCheckout < Base
      description "Finalize the checkout for a #{Order.model_name.human} in checking_out status. " \
                  "Completes the order and automatically issues an invoice."

      param :order_receipt_number,
        desc: "Receipt number of the order to finalize (e.g. ORD-2026-0001)",
        required: true
      param :cashier_id, desc: "ID of the cashier finalizing the order (optional)", required: false

      def execute(order_receipt_number:, cashier_id: nil)
        order = Order.find_by!(receipt_number: order_receipt_number)
        unless order.checking_out?
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: Order #{order_receipt_number} is not in checking_out status"
            }.to_json
          )
        end

        FinalizeOrderJob.perform_now(order_id: order.id, cashier_id: cashier_id)

        order.reload
        invoice = order.invoice

        halt(
          {
            status: :unfullfilled,
            message: "Success: Order #{order_receipt_number} completed.",
            data: {type: "order", toon: "#{order.to_string_toon_chat}\n---\n#{invoice.to_string_toon_chat}"}
          }.to_json
        )
      rescue ActiveRecord::RecordNotFound => e
        halt({status: :unfullfilled, message: "Failure: #{e.message}"}.to_json)
      rescue => e
        halt({status: :unfullfilled, message: "Error: #{e.message}"}.to_json)
      end
    end
  end
end
