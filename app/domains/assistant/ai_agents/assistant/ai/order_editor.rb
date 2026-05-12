# frozen_string_literal: true

module Assistant
  module AI
    # Pure Ruby — no LLM. Wraps line-item add/remove on Commerce::Order
    # in named methods returning structured payloads.
    #
    # The caller passes the order and an already-resolved catalog item
    # (Catalog::Service or Catalog::Product). OrderEditor handles the
    # kind enum mapping and the unit_price/description copy.
    class OrderEditor
      def self.add!(order:, catalog_item:, quantity: 1)
        item = order.line_items.build(
          kind:         kind_for(catalog_item),
          description:  catalog_item.name,
          unit_price:   catalog_item.price,
          unit_qty:     quantity,
          catalog_item: catalog_item
        )
        order.save!
        { order: order.reload, item: item }
      end

      def self.remove!(order_item:)
        order = order_item.order
        order_item.destroy!
        { order: order.reload, item: order_item }
      end

      def self.kind_for(catalog_item)
        klass_name = catalog_item.class.name
        klass_name.end_with?("::Product") ? :product : :service
      end
    end
  end
end
