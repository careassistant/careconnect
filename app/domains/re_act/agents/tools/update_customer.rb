# frozen_string_literal: true

module ReAct
  module Tools
    class UpdateCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "update_customer"
      def description = "Update an existing customer's fields."
      def confirmable? = true

      def schema
        {
          customer_code: {type: :string, description: "Customer code (e.g. CABC1)", required: true},
          full_name: {type: :string, description: "New full name"},
          phone: {type: :string, description: "New phone number"},
          email: {type: :string, description: "New email"}
        }
      end

      def preflight(args)
        return if Customer::Record.find_by_hashid(args["customer_code"], skip_invalid: true)

        "no customer found for code '#{args["customer_code"]}'"
      end

      # rubocop:disable Lint/UnusedMethodArgument
      def call(context:, customer_code:, full_name: nil, phone: nil, email: nil)
        customer = Customer::Record.find_by_hashid(customer_code, skip_invalid: true)
        return Failure[:tool_error, "no customer found for code '#{customer_code}'"] unless customer

        changed = apply_changes(customer, full_name, phone, email)
        return Failure[:tool_error, "no changes given"] if changed.empty?

        customer.save!
        broadcast_customer(customer)

        Success({code: customer.code, changed_fields: changed, summary: summarize(customer, changed)})
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def apply_changes(customer, full_name, phone, email)
        changed = []
        if full_name.present? && full_name != customer.full_name
          customer.name = full_name
          changed << "full_name"
        end
        if phone.present? && phone != customer.msisdn
          customer.msisdn = phone
          changed << "phone"
        end
        if email.present? && email != customer.email
          customer.email = email
          changed << "email"
        end
        changed
      end

      def summarize(customer, changed)
        "Updated #{customer.full_name} (#{customer.code}): #{changed.join(", ")}"
      end
    end
  end
end
