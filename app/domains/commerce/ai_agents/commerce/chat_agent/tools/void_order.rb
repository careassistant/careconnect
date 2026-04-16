# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class VoidOrder < Base
      description "Cancel/void a #{Order.model_name.human}. " \
                  "Works on any order that is not already completed, cancelled, or refunded."

      param :order_receipt_number,
        desc: "Receipt number of the order to cancel (e.g. ORD-2026-0001)",
        required: true
      param :cancellation_reason,
        desc: "Reason for cancelling the order",
        required: true

      def execute(order_receipt_number:, cancellation_reason:)
        order = Order.find_by!(receipt_number: order_receipt_number)

        if order.status.in?(Order::TERMINAL_STATUSES)
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: Order #{order_receipt_number} is #{order.status} and cannot be cancelled"
            }.to_json
          )
        end

        order.update!(status: :cancelled, cancellation_reason: cancellation_reason, cancelled_by: @chat.account)
        broadcast_orders(order.id)

        halt(
          {
            status: :unfullfilled,
            message: "Success: Order #{order_receipt_number} has been cancelled",
            data: {type: "order", toon: order.to_string_toon_chat}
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
