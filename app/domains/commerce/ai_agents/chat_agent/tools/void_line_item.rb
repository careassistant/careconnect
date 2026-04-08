# frozen_string_literal: true

module Commerce
  module ChatAgent
    module Tools
      class VoidLineItem < Base
        description "Remove a service or a product item to a " \
                    "#{Order.model_name.human} that is currently being checked out. " \
                    "Only works on orders in checking_out status."

        param :order_receipt_number, desc: "Receipt number of the order (e.g. ORD-2026-0001)", required: true
        object :order_items, description: "Order item to add", required: true do
          array :service_codes, of: :string, desc: "Service code's of the item to remove", required: false
          array :product_skus, of: :string, desc: "Product sku's of the item to remove", required: false
        end

        def execute(order_receipt_number:, order_items:)
          @order = Order.find_by!(receipt_number: order_receipt_number)
          return "Failure: Order #{order_receipt_number} is not in checking_out status" unless order.checking_out?

          order.transaction do
            void_service_catalog_items(order_items.fetch('service_codes', []))
            void_product_catalog_items(order_items.fetch('product_skus', []))
          end
          order.save!

          "Success: Removed items to order #{order_receipt_number}"
        rescue ActiveRecord::RecordNotFound => e
          "Failure: #{e.message}"
        rescue => e
          halt({tool: name, error: e.message})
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
end
