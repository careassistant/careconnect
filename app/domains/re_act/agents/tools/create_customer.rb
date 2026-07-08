# frozen_string_literal: true

module ReAct
  module Tools
    class CreateCustomer < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "create_customer"
      def description = "Create a new customer."

      def schema
        {
          full_name: {type: :string, description: "Customer full name", required: true},
          phone: {type: :string, description: "Optional phone number (E.164, e.g. +639171234567)"},
          email: {type: :string, description: "Optional email"}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, full_name:, phone: nil, email: nil)
        if (dup = find_duplicate(phone))
          return Failure[:tool_error, "phone already belongs to #{dup.full_name} (#{dup.code})"]
        end

        customer = build_customer(full_name:, phone:, email:)
        broadcast_customer(customer)

        Success({id: customer.id, code: customer.code, summary: "Created #{customer.full_name} (#{customer.code})"})
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def build_customer(full_name:, phone:, email:)
        customer        = Customer::Record.new(name: full_name)
        customer.msisdn = phone if phone.present?
        customer.email  = email if email.present?
        customer.save!
        customer
      end

      def find_duplicate(phone)
        return nil if phone.blank?

        Customer::Record.find_by(msisdn: phone)
      end
    end
  end
end
