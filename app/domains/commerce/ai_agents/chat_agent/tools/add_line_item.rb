# frozen_string_literal: true

module Commerce
  module ChatAgent
    module Tools
      class AddLineItem < Base
        description "Add a retail product or service item to a " \
                    "#{Commerce::Order.model_name.human} that is currently being checked out. " \
                    "Only works on orders in checking_out status."

        param :order_receipt_number, desc: "Receipt number of the order (e.g. ORD-2026-0001)", required: true
        param :catalog_item_code, desc: "Code of the catalog item to add", required: true
        param :unit_qty, desc: "Quantity (default: 1)", required: false
        param :description, desc: "Description override (defaults to catalog item name)", required: false

        def execute(order_receipt_number:, catalog_item_code:, unit_qty: 1, description: nil)
          order = Commerce::Order.find_by!(receipt_number: order_receipt_number)
          return "Failure: Order #{order_receipt_number} is not in checking_out status" unless order.checking_out?

          catalog_item = Catalog::Service.find_by!(code: catalog_item_code)

          order.line_items.build(
            kind: :service,
            description: description.presence || catalog_item.name,
            unit_price: catalog_item.price,
            unit_qty: unit_qty.to_i,
            catalog_item: catalog_item
          )
          order.save!

          "Success: Added #{catalog_item.name} x#{unit_qty} to order #{order_receipt_number}"
        rescue ActiveRecord::RecordNotFound => e
          "Failure: #{e.message}"
        rescue => e
          {tool: name, error: e.message}
        end
      end
    end
  end
end
