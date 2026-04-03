# frozen_string_literal: true

module Assistant
  class SendAvailableServicesJob < BaseJob
    def perform(account_id)
      @account = Account.find(account_id)
      broadcast_to(
        account.current_tenant,
        catalog_services
      )
    end

    def catalog_services
      Jbuilder.new do |json|
        json.catalog_services Catalog::Service.available do |service|
          json.extract!(service, :id, :name, :description, :price)
        end
      end.attributes!.with_indifferent_access
    end
  end
end
