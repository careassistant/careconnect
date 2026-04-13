# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class AddLineItem < Base
      description "Add a service or product item to a " \
                  "#{Order.model_name.human} that is currently being checked out. " \
                  "Only works on orders in checking_out status."

      params do
        string :order_receipt_number, description: "Receipt number of the order (e.g. ORD-2026-0001)"
        object :order_items, description: "Order item to add" do
          array :service_codes,
            of: :string,
            description: "Service code's of the item to add, duplicated service code's indicates the unit qty to add",
            required: false

          array :product_skus,
            of: :string,
            description: "Product sku's of the item to add, duplicated product sku's indicates the unit qty to add",
            required: false
        end
      end

      def execute(order_receipt_number:, order_items:)
        @order = Order.find_by!(receipt_number: order_receipt_number)
        unless order.checking_out?
          return halt(
            {
              status: :done,
              message: "Failure: Order #{order_receipt_number} is not in checking_out status"
            }.to_json
          )
        end

        add_service_catalog_items(order_items.fetch("service_codes", []))
        add_product_catalog_items(order_items.fetch("product_skus", []))
        order.save!

        broadcast_orders(order.id)

        halt(
          {
            status: :done,
            message: "Success: Added items to order #{order_receipt_number}",
            data: {type: "order", toon: order.to_string_hash_chat.to_toon}
          }.to_json
        )
      rescue ActiveRecord::RecordNotFound => e
        halt({status: :done, message: "Failure: #{e.message}"}.to_json)
      rescue => e
        halt({status: :done, message: "Error: #{e.message}"}.to_json)
      end

      def add_service_catalog_items(service_codes)
        find_service_items(codes: service_codes).each do |service|
          order.line_items.add_catalog_item(
            service,
            unit_qty: service_codes.count(service.code)
          )
        end
      end

      def add_product_catalog_items(product_skus)
        find_product_skus(skus: product_skus).each do |product|
          order.line_items.add_catalog_item(
            product,
            unit_qty: product_skus.count(product.sku)
          )
        end
      end
    end
  end
end
