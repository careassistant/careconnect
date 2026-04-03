# frozen_string_literal: true

module Assistant
  class SendAvailableProvidersJob < BaseJob
    def perform
      broadcast_to(
        current_tenant,
        available_providers_today
      )
    end

    def available_providers_today
      Jbuilder.new do |json|
        json.providers query_providers_today do |pro|
          json.extract!(pro, :name, :code)
        end
      end.attributes!.with_indifferent_access
    end

    def query_providers_today
      Provider.available_today
    end
  end
end
