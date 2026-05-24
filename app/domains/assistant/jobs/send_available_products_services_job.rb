# frozen_string_literal: true

module Assistant
  class SendAvailableProductsServicesJob < BaseJob
    def perform
      broadcast_to(
        current_tenant,
        catalog_products_and_services
      )
    end

    def catalog_products_and_services
      Jbuilder.new do |json|
        json.catalog_products Catalog::Product.available.map(&:to_string_hash_chat)
        json.catalog_services Catalog::Service.available.map(&:to_string_hash_chat)
      end.attributes!.with_indifferent_access
    end
  end
end
