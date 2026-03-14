# frozen_string_literal: true

module Customer
  module ChatAgent::Tools
    class Find < Assistant::BaseTool
      description "Finds existing customer information"

      params do  # the params DSL is only available in v1.9+. older versions should use the param helper instead
        string :code, description: "#{Customer.t(:code)}", required: false
        string :name, description: "#{Customer.t(:full_name)}", required: false
        string :address, description: "#{Customer.t(:full_address)}", required: false
        string :email, description: "#{Customer.t(:email)}", required: false
        string :phone, description: "#{Customer.t(:msisdn)}", required: false
        string :birth_date, description: "string date time in ISO8601 format, query when was the #{Customer.t(:term)} #{Customer.t(:birth_date)}", required: false

        object :created_at, description: "An object of date range criteria for #{Customer.t(:term)} #{Customer.t(:created_at)}", required: false do
          string :date_start, description: "string starting date time in ISO8601 format"
          string :date_end, description: "string ending date time in ISO8601 format", required: false
        end
      end

      def execute(
        code: nil, name: nil, address: nil, email: nil, phone: nil,
        created_at: nil, birth_date: nil
      )
        customers = Record.browse.order(created_at: :desc)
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

        # customers = customers.anonymous if [email, phone].compact.none?

        query = [name, address, email, phone].join(" ").strip

        customers = customers.where(code: code) if code.present?
        if query.present?
          customers = customers.hybrid_search( query,
            match: %w[name email msisdn address_line_1 address_line_2 state city country_code]
          )
        end

        customers_output(customers.limit(RESULT_LIMIT), query)

      rescue => e
        { tool: self.name, error: e.message }
      end

      def customers_output(customers, query)
        return "Failure: No matching #{Customer.t(:term)} record found" if customers.none?

        output = customers.filter_map do |customer|
          next if customer.respond_to?(:neighbor_distance) && customer.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

          customer.to_string_toon_ai
        end.join("\n\n")

        return "Failure: Improve #{query} to refine better matching results" if customers.any? && output.blank?

        return "Failure: No matching #{Customer.t(:term)} record found" if output.blank?

        [
          "Success:",
          output
        ].join("\n")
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
          date_start = created_at.fetch('date_start')
          date_end   = created_at.fetch('date_end', nil)

          date_range = if date_end.blank?
                         Time.zone.parse(date_start).all_day..
                       else
                         Time.zone.parse(date_start).beginning_of_day..Time.zone.parse(date_end).end_of_day
                       end

          customers = customers.where(created_at: date_range)
        end

        customers
      end
    end
  end
end
