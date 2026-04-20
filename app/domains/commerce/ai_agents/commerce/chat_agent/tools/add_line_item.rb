# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class AddLineItem < Base
      description "Add a service or product item to a " \
                  "#{Order.model_name.human} that is currently being checked out. " \
                  "Only works on orders in checking_out status."

      params do # rubocop:disable Metrics/BlockLength
        string :order_receipt_number, description: "Receipt number of the order (e.g. ORD-2026-0001)"
        object :order_items, description: "Order item to add" do
          array :service_codes,
            required: false,
            of: :string,
            description: "Service code's of the item to add, duplicated service code's indicates the unit qty to add"

          array :product_skus,
            required: false,
            of: :string,
            description: "Product sku's of the item to add, duplicated product sku's indicates the unit qty to add"

          array :line_items, required: false do
            object do
              string :kind, enum: %w[tax surcharge fee penalty tip discount voucher]
              string :description, description: "description of the item", required: false
              any_of :amount do
                number :percent,
                  minimum: 1,
                  maximum: 100,
                  description: "percentage 1 to 100"
                number :unit_price,
                  minimum: 1_00,
                  maximum: 1_000_000_00,
                  description: "unit price in cents" # in cents, 1M
              end
            end
          end
        end
      end

      def execute(order_receipt_number:, order_items:, _line_items: []) # rubocop:disable Metrics/MethodLength
        @order = Order.find_by!(receipt_number: order_receipt_number)

        unless order.checking_out?
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: Order #{order_receipt_number} is not in checking_out status"
            }.to_json
          )
        end

        if blank?(order_items)
          return halt(
            {
              status: :unfullfilled,
              message: "Failure: Empty line_items"
            }.to_json
          )
        end

        add_service_catalog_items(order_items.fetch("service_codes", []))
        add_product_catalog_items(order_items.fetch("product_skus", []))
        add_line_items(order_items.fetch("line_items", []))
        order.save!

        broadcast_orders(order.id)

        halt(
          {
            status: :done,
            message: "Success: Items added to order #{order_receipt_number}",
            data: {type: "order", toon: order.to_string_hash_chat.to_toon}
          }.to_json
        )
      rescue ActiveRecord::RecordNotFound => e
        halt({status: :unfullfilled, message: "Failure: #{e.message}"}.to_json)
      rescue => e
        halt({status: :unfullfilled, message: "Error: #{e.message}"}.to_json)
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

      def add_line_items(line_items)
        line_items.each do |item|
          order.line_items.add(item)
        end
      end

      def blank?(order_items)
        [
          order_items.fetch("service_codes", []).blank?,
          order_items.fetch("product_skus", []).blank?,
          order_items.fetch("line_items", []).blank?
        ].all?
      end
    end
  end
end
