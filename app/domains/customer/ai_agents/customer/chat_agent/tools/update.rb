# frozen_string_literal: true

module Customer
  module ChatAgent::Tools
    class Update < Assistant::BaseTool
      description "Create a new customer record"

      param :code, desc: "#{Customer.t(:code)}", required: true
      param :name, desc: "#{Customer.t(:full_name)}", required: false
      param :address, desc: "#{Customer.t(:full_address)}", required: false
      param :email, desc: "#{Customer.t(:email)}", required: false
      param :phone, desc: "#{Customer.t(:msisdn)}", required: false
      param :birth_date, desc: "string date time in ISO8601 format, query when was the #{Customer.t(:term)} #{Customer.t(:birth_date)}", required: false

      def execute(code:, name: nil, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
        customer = Record.browse.find_by!(code: code)

        params = {
          name: name,
          age: age,
          full_address: address,
          email: email,
          msisdn: phone,
          birth_date: birth_date
        }

        params.each do |attr, value|
          next if value.blank?

          customer.send(:"#{attr}=", value)
        end

        if customer.valid? && customer.save
          customer.create_activity(:update, owner: @chat.account, params: params.compact)
          "Success: Customer updated #{customer.to_string_toon_ai}"
        else
          "Failure: #{customer.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotFound
        "Failure: Customer's #{Customer.t(:code)} #{code} does not exists"
      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
