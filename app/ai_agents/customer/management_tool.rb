# frozen_string_literal: true

module Customer
  class ManagementTool < ApplicationTool
    option :conversation

    # INFO: Create Action
    # -------------------
    define_function :create, description: "Creates a new customer record" do
      property :name,
        type: "string",
        description: "#{Customer.t(:full_name)}",
        required: true
      property :age,
        type: "integer",
        description: "#{Customer.t(:age)}",
        required: false
      property :address,
        type: "string",
        description: "#{Customer.t(:full_address)}",
        required: false
      property :email,
        type: "string",
        description: "#{Customer.t(:email)}",
        required: false
      property :phone,
        type: "string",
        description: "#{Customer.t(:msisdn)}",
        required: false
      property :birth_date,
        type: "string",
        description: "#{Customer.t(:birth_date)}",
        required: false
    end

    def create(name:, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
      customer = Record.new(
        name: name,
        age: age,
        email: email,
        msisdn: phone,
        full_address: address,
        birth_date: birth_date
      )

      if customer.valid? && customer.save
        customer.create_activity(:create, owner: conversation.owner)
        "Success: Customer record created #{customer.to_string_json_ai}"
      else
        "Failure: Invalid #{customer.errors.full_messages.to_sentence} "
      end
    end

    # INFO: Search Action
    # -------------------
    define_function :search, description: "Search customer's record" do
      property :code,
        type: "string",
        description: "#{Customer.t(:code)}",
        required: false
      property :name,
        type: "string",
        description: "#{Customer.t(:full_name)}",
        required: false
      property :address,
        type: "string",
        description: "#{Customer.t(:full_address)}",
        required: false
      property :email,
        type: "string",
        description: "#{Customer.t(:email)}",
        required: false
      property :phone,
        type: "string",
        description: "#{Customer.t(:msisdn)}",
        required: false

      property :created_at,
        type: "object",
        required: false,
        description: "An object of date range criteria for #{Customer.t(:term)} #{Customer.t(:created_at)}" do
        property :date_start,
          type: "string",
          description: "string starting date time in ISO8601 format",
          required: true
        property :date_end, type: "string", description: "string ending date time in ISO8601 format", required: false
      end

      property :birth_date,
        type: "string",
        description: "string date time in ISO8601 format, query when was the #{Customer.t(:term)} #{Customer.t(:birth_date)}",
        required: false
    end

    def search(
      code: nil, name: nil, address: nil, email: nil, phone: nil,
      created_at: nil, birth_date: nil
    )
      customers = Record.browse
      return "Please select the search criteria for seaching #{Customer.t(:term)} record" if [
        code,
        name,
        address,
        email,
        phone,
        created_at,
        birth_date
      ].compact.blank?

      if [created_at, birth_date].compact.present?
        customers = search_customers_by_date(
          created_at: created_at,
          birth_date: birth_date
        )
      end

      query = [name, address, email, phone].join(" ").strip

      customers = customers.where(code: code) if code.present?
      customers = customers.search_name(name) if name.present? && Record.browse.search_name(name).any?
      customers = customers.search_vector(query, limit: RESULT_LIMIT) if query.present?

      customers_output(customers.limit(RESULT_LIMIT), query)
    end

    def search_customers_by_date(created_at: nil, birth_date: nil)
      customers = Record.browse
      if birth_date.present?
        birthday       = Date.parse(birth_date)
        birthday_query = customers.where(birth_date: birthday)

        if birthday.month == 1 && birthday.day == 1
          birthday_query = birthday_query.or(customers.where(birth_date: birthday.all_year))
        elsif birthday.day == 1
          birthday_query = birthday_query.or(customers.where(birth_date: birthday.all_month))
        end

        customers = birthday_query
      end

      if created_at.present?
        date_start = created_at.fetch(:date_start)
        date_end   = created_at.fetch(:date_end, nil)

        date_range = if date_end.blank?
                       Time.zone.parse(date_start).all_day
                     else
                       Time.zone.parse(date_start).beginning_of_day..Time.zone.parse(date_end).end_of_day
                     end

        customers = customers.where(created_at: date_range)
      end

      customers
    end

    def customers_output(customers, query)
      return "Failure: No matching #{Customer.t(:term)} record found" if customers.none?

      output = customers.filter_map do |customer|
        next if customer.respond_to?(:neighbor_distance) && customer.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

        customer.to_string_json_ai
      end.join("\n\n")

      return "Failure: Improve #{query} to refine better matching results" if customers.any? && output.blank?

      return "Failure: No matching #{Customer.t(:term)} record found" if output.blank?

      [
        "Success:",
        output
      ].join("\n")
    end

    # INFO: Update Action
    # -------------------
    define_function :update, description: "Update customer's record" do
      property :code,
        type: "string",
        description: "#{Customer.t(:code)}",
        required: true

      property :name,
        type: "string",
        description: "#{Customer.t(:full_name)}",
        required: true
      property :age,
        type: "integer",
        description: "#{Customer.t(:age)}",
        required: false
      property :email,
        type: "string",
        description: "#{Customer.t(:email)}",
        required: false
      property :phone,
        type: "string",
        description: "#{Customer.t(:msisdn)}",
        required: false
      property :address,
        type: "string",
        description: "#{Customer.t(:full_address)}",
        required: false
      property :birth_date,
        type: "string",
        description: "string date time in ISO8601 format, customer's #{Customer.t(:birth_date)}",
        required: false
    end

    def update(code:, name: nil, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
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
        customer.create_activity(:update, owner: conversation.owner, params: params.compact)
        "Success: Customer updated #{customer.to_string_json_ai}"
      else
        "Failure: #{customer.errors.full_messages.to_sentence}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: Customer's #{Customer.t(:code)} #{code} does not exists"
    end
  end
end
