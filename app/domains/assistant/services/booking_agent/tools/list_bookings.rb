# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class ListBookings < Assistant::Tools::Base
        description "List a customer's and/or provider's bookings — past, current, or " \
                    "future. Provide at least one of customer_code/provider_code."
        param :customer_code, type: :string, required: false, desc: "Customer code (e.g. CABC1)"
        param :provider_code, type: :string, required: false, desc: "Provider code (e.g. PABC1)"
        param :status,
          type: :string,
          required: false,
          desc: "Filter by status: tentative, upcoming, in_session, occured, or cancelled. Omit for all."

        def self.read?  = true
        def self.write? = false

        def execute(customer_code: nil, provider_code: nil, status: nil)
          validation_error = validate_inputs(customer_code, provider_code, status)
          return validation_error if validation_error

          customer = find_customer_code(customer_code) if customer_code.present?
          return {error: "not_found"} if customer_code.present? && customer.nil?

          provider = Provider::Profile.find_by(code: provider_code) if provider_code.present?
          return {error: "provider_not_found"} if provider_code.present? && provider.nil?

          events = scoped_events(customer, provider, status)
          return {error: "no_bookings_found"} if events.empty?

          {bookings: events.map { |e| payload(e) }, total: events.size}
        end

        private

        def validate_inputs(customer_code, provider_code, status)
          return {error: "missing_filter"} if customer_code.blank? && provider_code.blank?

          return {error: "invalid_status"} if status.present? && Calendar::Event.statuses.exclude?(status)

          nil
        end

        def scoped_events(customer, provider, status)
          scope = Calendar::Event.order(starts_at: :desc)
          scope = scope.where(customer: customer) if customer
          scope = scope.where(owner: provider) if provider
          scope = scope.where(status: status) if status.present?
          scope.limit(10).to_a
        end

        def payload(event)
          {
            booking_code: event.hashid,
            customer_code: event.customer_code,
            customer_name: event.customer_full_name,
            provider_code: event.pro_code,
            provider_name: event.pro_full_name,
            schedule: event.schedule,
            status: event.status,
            service: event.service
          }
        end
      end
    end
  end
end
