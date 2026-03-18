# frozen_string_literal: true

module Customer
  module ChatAgent::Tools
    class Create < Assistant::BaseTool
      description "Create a new customer record"

      param :name, desc: "#{Customer.t(:full_name)}", required: true
      param :address, desc: "#{Customer.t(:full_address)}", required: false
      param :email, desc: "#{Customer.t(:email)}", required: false
      param :phone, desc: "#{Customer.t(:msisdn)}", required: false
      param :birth_date, desc: "string date time in ISO8601 format, query when was the #{Customer.t(:term)} #{Customer.t(:birth_date)}", required: false

      def execute(name:, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
        customer = Record.new(
          name: name,
          age: age,
          email: email,
          msisdn: phone,
          full_address: address,
          birth_date: birth_date
        )

        if customer.valid? && customer.save
          customer.create_activity(:create, owner: @chat.account)
          "Success: Customer record created #{customer.to_string_toon_ai}"
        else
          "Failure: Invalid #{customer.errors.full_messages.to_sentence} "
        end

      rescue => e
        { tool: self.name, error: e.message }
      end
    end
  end
end
