# frozen_string_literal: true

module Assistant
  module Tools
    class Base < RubyLLM::Tool

      def broadcast_customers_today(customer_ids = [])
        SendCustomersTodayJob.perform_later(customer_ids)
      end

      def broadcast_providers_availability
        SendAvailableProvidersJob.perform_later
      end
    end
  end
end
