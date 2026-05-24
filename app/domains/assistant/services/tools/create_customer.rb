# frozen_string_literal: true

module Assistant
  module Tools
    class CreateCustomer < Base
      description "Create a new customer."
      param :full_name, type: :string, required: true, desc: "Customer full name"
      param :phone, type: :string, required: false, desc: "Optional phone number (E.164, e.g. +639171234567)"
      param :email, type: :string, required: false, desc: "Optional email"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = true

      def execute(full_name:, phone: nil, email: nil)
        if (dup = find_duplicate(phone: phone))
          return {
            error: "duplicate",
            existing: {code: dup.code, full_name: dup.full_name, phone: dup.msisdn}
          }
        end

        customer = create_customer(full_name: full_name, phone: phone, email: email)

        {
          id: customer.id,
          code: customer.code,
          summary: "Created #{customer.full_name} (#{customer.code})"
        }
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end

      private

      def create_customer(full_name:, phone: nil, email: nil)
        customer        = Customer::Record.new(name: full_name)
        customer.msisdn = phone if phone.present?
        customer.email  = email if email.present?
        customer.save!
        customer
      ensure
        broadcast_customers customer
      end

      def find_duplicate(phone:)
        return nil if phone.blank?

        Customer::Record.where(msisdn: phone).first
      end
    end
  end
end
