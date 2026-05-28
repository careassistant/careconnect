# frozen_string_literal: true

module Assistant
  module Tools
    class UpdateCustomer < Base
      description "Update an existing customer's fields. ALWAYS confirm with the user."
      param :customer_code,
        type: :string,
        required: true,
        desc: "Customer code (e.g. C-ABC1), typically returned from find_customer"
      param :full_name, type: :string, required: false
      param :phone, type: :string, required: false
      param :email, type: :string, required: false

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(customer_code:, full_name: nil, phone: nil, email: nil)
        customer = Customer::Record.find_by(code: customer_code)
        return {error: "not_found"} unless customer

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

        return {error: "no_changes"} if changed.empty?

        customer.save!
        broadcast_customers customer

        {
          code: customer.code,
          changed_fields: changed,
          summary: summarize(customer, changed, phone, email)
        }
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end

      private

      def summarize(customer, changed, phone, email)
        bits = []
        bits << "name to #{customer.full_name}" if changed.include?("full_name")
        bits << "phone to #{phone}" if changed.include?("phone")
        bits << "email to #{email}" if changed.include?("email")
        "Updated #{customer.full_name} (#{customer.code}): #{bits.join(", ")}"
      end
    end
  end
end
