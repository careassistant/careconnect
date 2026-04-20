# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class VoidLineItem < Base
      description "Remove a service or a product item to a " \
                  "#{Order.model_name.human} that is currently being checked out. " \
                  "Only works on orders in checking_out status."

      params do
        string :order_receipt_number, description: "Receipt number of the order (e.g. ORD-2026-0001)"
        object :order_items, description: "Order item to add" do
          array :service_codes, of: :string, description: "Service code's of the item to remove", required: false
          array :product_skus, of: :string, description: "Product sku's of the item to remove", required: false
        end
      end

      def execute(order_receipt_number:, order_items:) # rubocop:disable Metrics/MethodLength
        @order = Order.find_by!(receipt_number: order_receipt_number)
        unless order.checking_out?
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: Order #{order_receipt_number} is not in checking_out status"
            }.to_json
          )
        end

        order.transaction do
          void_service_catalog_items(order_items.fetch("service_codes", []))
          void_product_catalog_items(order_items.fetch("product_skus", []))
        end
        order.save!
        broadcast_orders(order.id)

        halt(
          {
            status: :done,
            message: "Success: Removed items from order #{order_receipt_number}",
            data: {type: "order", toon: order.to_string_toon_chat}
          }.to_json
        )
      rescue ActiveRecord::RecordNotFound => e
        halt({status: :unfullfilled, message: "Failure: #{e.message}"}.to_json)
      rescue => e
        halt({status: :unfullfilled, message: "Error: #{e.message}"}.to_json)
      end

      def void_product_catalog_items(product_skus)
        order.line_items.destroy_catalog_items(find_product_skus(skus: product_skus))
      end

      def void_service_catalog_items(service_codes)
        order.line_items.destroy_catalog_items(find_service_items(codes: service_codes))
      end
    end
  end
end
