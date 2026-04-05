# frozen_string_literal: true

module Assistant
  class SendAvailableProductsServicesJob < BaseJob
    def perform
      broadcast_to(
        current_tenant,
        catalog_services
      )
    end

    def catalog_services
      Jbuilder.new do |json|
        json.catalog_services Catalog::Service.available do |service|
          json.extract!(service, :id, :name, :description, :price)
        end
        json.catalog_products Catalog::Product.available do |service|
          json.extract!(service, :id, :name, :description, :price)
        end
      end.attributes!.with_indifferent_access
    end
  end
end
