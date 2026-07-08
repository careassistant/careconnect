# frozen_string_literal: true

module ReAct
  module Tools
    class AddItemToOrder < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts
      include CashierRequired

      def name = "add_item_to_order"

      def description
        "Add services and/or products to an existing open order. Pass the order code with at " \
          "least one of service_codes or product_codes."
      end

      def confirmable? = true

      def schema
        {
          order_code: {type: :string, description: "Order code", required: true},
          service_codes: {type: :array, description: "Service codes to add"},
          product_codes: {type: :array, description: "Product codes to add"},
          unit_qty: {type: :integer, description: "Quantity applied to every item in this call (default: 1)"}
        }
      end

      def confirmation_message(args)
        order = find_order(args["order_code"])
        return super unless order

        items = describe_items(Array(args["service_codes"]) + Array(args["product_codes"]))
        return super if items.blank?

        Commerce::Order.t(:add_item_confirmation, items:, order: order.hashid)
      end

      def preflight(args)
        order = find_order(args["order_code"])
        return "no order found for code '#{args["order_code"]}'" unless order
        return "order '#{args["order_code"]}' is #{order.status}, not modifiable" unless order.modifiable?

        missing_catalog_message(Catalog::Service, Array(args["service_codes"]), "service") ||
          missing_catalog_message(Catalog::Product, Array(args["product_codes"]), "product")
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, order_code:, service_codes: [], product_codes: [], unit_qty: 1)
        order = find_order(order_code)
        return Failure[:tool_error, "no order found for code '#{order_code}'"] unless order
        return Failure[:tool_error, "order '#{order_code}' is #{order.status}, not modifiable"] unless order.modifiable?

        svc_codes = Array(service_codes)
        prd_codes = Array(product_codes)
        return Failure[:tool_error, "no service_codes or product_codes given"] if svc_codes.empty? && prd_codes.empty?

        services, failure = resolve_catalog(Catalog::Service, svc_codes, "service")
        return failure if failure

        products, failure = resolve_catalog(Catalog::Product, prd_codes, "product")
        return failure if failure

        build_response(order, services + products, [unit_qty.to_i, 1].max)
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def find_order(order_code)
        result = Commerce::Order.find_by_hashid(order_code, skip_invalid: true)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound
        nil
      end

      def build_response(order, records, qty)
        added = records.map { |r| order.line_items.add_catalog_item(r, unit_qty: qty) }
        order.save!
        broadcast_order(order)

        Success(
          {
            order_code: order.hashid,
            added: added.map { |li| {name: li.description, qty: li.unit_qty, amount_cents: li.amount_cents} },
            total_cents: order.total_cents,
            summary: "Added #{added.map(&:description).join(", ")} to order #{order.hashid}"
          }
        )
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end

      def resolve_catalog(klass, codes, label)
        return [[], nil] if codes.empty?

        records = klass.where(code: codes)
        missing = codes - records.pluck(:code)
        return [nil, Failure[:tool_error, "no #{label} found for code(s): #{missing.join(", ")}"]] if missing.any?

        [records.to_a, nil]
      end

      def missing_catalog_message(klass, codes, label)
        missing = codes - klass.where(code: codes).pluck(:code)
        "no #{label} found for code(s): #{missing.join(", ")}" if missing.any?
      end

      def describe_items(codes)
        return "" if codes.empty?

        (Catalog::Service.where(code: codes).pluck(:name) + Catalog::Product.where(code: codes).pluck(:name)).join(", ")
      end
    end
  end
end
