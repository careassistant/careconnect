# frozen_string_literal: true

module Assistant
  module Tools
    class AddItemToOrder < Base
      description "Add services and/or products to an existing order. " \
                  "Pass the order code (e.g. O-abc123) with at least one of service_codes or product_codes."

      param :order_code,
        type: :string,
        required: true,
        desc: "Order hashid, e.g. O-abc123"
      param :service_codes,
        type: :array,
        required: false,
        desc: "Service codes to add (e.g. [\"SVC-HAIRCUT\"])"
      param :product_codes,
        type: :array,
        required: false,
        desc: "Product codes to add (e.g. [\"PRD-GEL\"])"
      param :unit_qty,
        type: :integer,
        required: false,
        desc: "Quantity applied to every item in this call (default: 1)"

      def self.read?               = false
      def self.write?              = true
      def self.trusted?            = true
      def self.cashier_required?   = true

      def execute(order_code:, service_codes: [], product_codes: [], unit_qty: 1)
        order = find_order(order_code)
        return {error: "not_found"} unless order
        return {error: "order_not_modifiable", status: order.status} unless order.modifiable?

        svc_codes = Array(service_codes)
        prd_codes = Array(product_codes)
        return {error: "no_items"} if svc_codes.empty? && prd_codes.empty?

        services = resolve_catalog(Catalog::Service, svc_codes, :service_not_found)
        return services if services.is_a?(Hash)

        products = resolve_catalog(Catalog::Product, prd_codes, :product_not_found)
        return products if products.is_a?(Hash)

        build_response(order, services + products, [unit_qty.to_i, 1].max)
      end

      private

      def find_order(order_code)
        result = Commerce::Order.find_by_hashid(order_code)
        result.is_a?(Array) ? nil : result
      rescue ActiveRecord::RecordNotFound
        nil
      end

      def build_response(order, records, qty)
        added = records.map { |r| order.line_items.add_catalog_item(r, unit_qty: qty) }
        order.save!
        broadcast_orders order
        {
          order_code: order.hashid,
          added: added.map { |li| {name: li.description, qty: li.unit_qty, amount_cents: li.amount_cents} },
          total_cents: order.total_cents
        }
      end

      def resolve_catalog(klass, codes, error_key)
        return [] if codes.empty?

        records = klass.where(code: codes)
        missing = codes - records.pluck(:code)
        return {error: error_key.to_s, codes: missing} if missing.any?

        records.to_a
      end
    end
  end
end
