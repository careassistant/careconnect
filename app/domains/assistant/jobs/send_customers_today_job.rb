# frozen_string_literal: true

module Assistant
  class SendCustomersTodayJob < BaseJob
    def perform(filter_customer_ids = [])
      broadcast_to(
        current_tenant,
        customers_today(filter_customer_ids)
      )
    end

    def customers_today(...)
      Jbuilder.new do |json|
        json.customers query_customers_today(...).map(&:to_string_hash_chat)
      end.attributes!.with_indifferent_access
    end

    def query_customers_today(filter_customer_ids)
      Customer.query_customers_today(filter_customer_ids)
    end
  end
end
