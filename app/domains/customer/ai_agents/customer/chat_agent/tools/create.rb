# frozen_string_literal: true

module Customer
  module ChatAgent::Tools
    class Create < Assistant::BaseTool
      description "Create a new customer record"

      param :name, desc: Customer.t(:full_name).to_s, required: true
      param :address, desc: Customer.t(:full_address).to_s, required: false
      param :email, desc: Customer.t(:email).to_s, required: false
      param :phone, desc: Customer.t(:msisdn).to_s, required: false
      param :birth_date,
        desc: "string date time in ISO8601 format, " \
              "query when was the #{Customer.t(:term)} #{Customer.t(:birth_date)}",
        required: false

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
          halt(
            {
              status: :done,
              message: "Success: Customer record created",
              data: {type: "customer", toon: customer.to_string_toon_ai}
            }.to_json
          )
        else
          halt({status: :unfulfilled, message: "Failure: Invalid #{customer.errors.full_messages.to_sentence}"}.to_json)
        end
      rescue => e
        halt({status: :unfulfilled, message: "Error: #{e.message}"}.to_json)
      end
    end
  end
end
