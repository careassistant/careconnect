# frozen_string_literal: true

module Customer
  module ChatAgent::Tools
    class Update < Assistant::BaseTool
      description "Update an existing customer record"

      param :code, desc: Customer.t(:code).to_s, required: true
      param :name, desc: Customer.t(:full_name).to_s, required: false
      param :address, desc: Customer.t(:full_address).to_s, required: false
      param :email, desc: Customer.t(:email).to_s, required: false
      param :phone, desc: Customer.t(:msisdn).to_s, required: false
      param :birth_date,
        desc: "string date time in ISO8601 format, " \
              "query when was the #{Customer.t(:term)} #{Customer.t(:birth_date)}",
        required: false

      def execute(code:, **attrs)
        customer = Record.browse.find_by!(code: code)
        params   = build_params(attrs)
        apply_params(customer, params)

        if customer.valid? && customer.save
          customer.create_activity(:update, owner: @chat.account, params: params.compact)
          halt(
            {
              status: :done,
              message: "Success: Customer updated",
              data: {type: "customer", toon: customer.to_string_toon_ai}
            }.to_json
          )
        else
          halt({status: :unfulfilled, message: "Failure: #{customer.errors.full_messages.to_sentence}"}.to_json)
        end
      rescue ActiveRecord::RecordNotFound
        halt({status: :unfulfilled, message: "Failure: Customer's #{Customer.t(:code)} #{code} does not exist"}.to_json)
      rescue => e
        halt({status: :unfulfilled, message: "Error: #{e.message}"}.to_json)
      end

      private

      def build_params(attrs)
        {
          name: attrs[:name],
          age: attrs[:age],
          full_address: attrs[:address],
          email: attrs[:email],
          msisdn: attrs[:phone],
          birth_date: attrs[:birth_date]
        }
      end

      def apply_params(customer, params)
        params.each do |attr, value|
          next if value.blank?

          customer.send(:"#{attr}=", value)
        end
      end
    end
  end
end
