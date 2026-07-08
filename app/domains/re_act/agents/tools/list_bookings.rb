# frozen_string_literal: true

module ReAct
  module Tools
    class ListBookings < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_bookings"

      def description
        "List a customer's and/or provider's bookings — past, current, or future. " \
          "Provide at least one of customer_code/provider_code."
      end

      def schema
        {
          customer_code: {
            type: :string,
            description: "Customer code (e.g. CABC1)"
          },
          provider_code: {
            type: :string,
            description: "Provider code (e.g. PABC1)"
          },
          status: {
            type: :string,
            description: "Filter by status: tentative, upcoming, in_session, " \
                         "occured, or cancelled. Omit for all."
          }
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, customer_code: nil, provider_code: nil, status: nil)
        error = validation_failure(customer_code, provider_code, status)
        return error if error

        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true) if customer_code.present?
        if customer_code.present? && customer.nil?
          return Failure[:tool_error, "no customer found for code '#{customer_code}'"]
        end

        provider = Provider::Profile.find_by(code: provider_code) if provider_code.present?
        if provider_code.present? && provider.nil?
          return Failure[:tool_error, "no provider found for code '#{provider_code}'"]
        end

        scope = scoped_events(customer, provider, status)
        return Failure[:tool_error, "no bookings found"] if scope.none?

        Success({bookings: scope.limit(10).map { |e| payload(e) }, total: scope.count})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def validation_failure(customer_code, provider_code, status)
        if customer_code.blank? && provider_code.blank?
          return Failure[:tool_error, "provide at least one of customer_code/provider_code"]
        end
        if status.present? && Calendar::Event.statuses.exclude?(status)
          return Failure[:tool_error, "invalid status '#{status}'"]
        end

        nil
      end

      def scoped_events(customer, provider, status)
        scope = Calendar::Event.order(starts_at: :desc)
        scope = scope.where(customer:) if customer
        scope = scope.where(owner: provider) if provider
        scope = scope.where(status:) if status.present?
        scope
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
