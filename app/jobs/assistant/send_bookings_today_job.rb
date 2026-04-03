# frozen_string_literal: true

module Assistant
  # NOTE: WIP , might not be needed
  class SendBookingsTodayJob < BaseJob
    def perform(account_id, filter_customer_ids = [])
      @account = Account.find(account_id)
      broadcast_to(
        account.current_tenant,
        customers_today(filter_customer_ids)
      )
    end

    def customers_today(...)
      Jbuilder.new do |json|
        json.booked_customers query_customers_today(...) do |customer|
          json.extract!(customer, :id, :name, :code)
          json.bookings(customer.booked_events.map(&:to_string_hash_queue))
        end
      end.attributes!.with_indifferent_access
    end

    def query_customers_today(filter_customer_ids)
      query = Customer.booked_today
      filter_customer_ids.any? ? query.where(id: filter_customer_ids) : query
    end
  end
end
