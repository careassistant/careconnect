# frozen_string_literal: true

module Commerce
  module ChatAgent::Tools
    class Base < Assistant::BaseTool
      attr_reader :order

      def find_service_items(codes:)
        Catalog::Service.where(code: codes)
      end

      def find_product_skus(skus:)
        Catalog::Product.where(sku: skus)
      end

      def broadcast_orders(id)
        Assistant::SendOrdersTodayJob.perform_later(id)
      end
    end
  end
end
