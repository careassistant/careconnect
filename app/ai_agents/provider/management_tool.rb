# frozen_string_literal: true

module Provider
  class ManagementTool < ApplicationTool
    # INFO: Create Action
    # -------------------
    define_function :create, description: "Creates a new #{Provider.t(:term)} record" do
      property :name,
        type: "string",
        description: "#{Provider.t(:full_name)}",
        required: true
      property :age,
        type: "integer",
        description: "#{Provider.t(:age)}",
        required: false
      property :address,
        type: "string",
        description: "#{Provider.t(:full_address)}",
        required: false
      property :email,
        type: "string",
        description: "#{Provider.t(:email)}",
        required: false
      property :phone,
        type: "string",
        description: "#{Provider.t(:msisdn)}",
        required: false
      property :birth_date,
        type: "string",
        description: "#{Provider.t(:birth_date)}",
        required: false
    end

    def create(name:, address: nil, phone: nil, birth_date: nil)
      profile = Profile.new(
        name: name,
        # msisdn: phone,
        # full_address: address,
        birth_date: birth_date
      )

      profile.contacts.number!(identity: phone) if phone.present?
      profile.contacts.address!(identity: address) if address.present?

      if profile.valid? && profile.save
        "Success: #{Profile.t(:term)} record created #{profile.to_string_json_ai}"
      else
        "Failure: Invalid #{profile.errors.full_messages.to_sentence} "
      end
    end

    # INFO: Search Action
    # -------------------
    define_function :search, description: "Search customer's record" do
      property :code,
        type: "string",
        description: "#{Provider.t(:code)}",
        required: false
      property :name,
        type: "string",
        description: "#{Provider.t(:full_name)}",
        required: false
      property :address,
        type: "string",
        description: "#{Provider.t(:full_address)}",
        required: false
      property :email,
        type: "string",
        description: "#{Provider.t(:email)}",
        required: false
      property :phone,
        type: "string",
        description: "#{Provider.t(:msisdn)}",
        required: false

      property :created_at,
        type: "object",
        required: false,
        description: "An object of date range criteria for #{Provider.t(:term)} #{Provider.t(:created_at)}" do
        property :date_start,
          type: "string",
          description: "string starting date time in ISO8601 format",
          required: true
        property :date_end, type: "string", description: "string ending date time in ISO8601 format", required: false
      end

      property :birth_date,
        type: "string",
        description: "string date time in ISO8601 format, query when was the #{Provider.t(:term)} #{Provider.t(:birth_date)}",
        required: false
    end

    def search(
      code: nil, name: nil, address: nil, email: nil, phone: nil,
      created_at: nil, birth_date: nil
    )
      profiles = Profile.browse
      return "Please select the search criteria for seaching #{Provider.t(:term)} record" if [
        code,
        name,
        address,
        email,
        phone,
        created_at,
        birth_date
      ].compact.blank?

      if [created_at, birth_date].compact.present?
        profiles = search_profiles_by_date(
          created_at: created_at,
          birth_date: birth_date
        )
      end

      query = [name, address, email, phone].join(" ").strip

      profiles = profiles.where(code: code) if code.present?
      profiles = profiles.search_name(name) if name.present? && Profile.browse.search_name(name).any?
      profiles = profiles.search_vector(query, limit: RESULT_LIMIT) if query.present?

      profiles_output(profiles.limit(RESULT_LIMIT), query)
    end

    def search_profiles_by_date(created_at: nil, birth_date: nil)
      profiles = Profile.browse
      if birth_date.present?
        birthday       = Date.parse(birth_date)
        birthday_query = profiles.where(birth_date: birthday)

        if birthday.month == 1 && birthday.day == 1
          birthday_query = birthday_query.or(profiles.where(birth_date: birthday.all_year))
        elsif birthday.day == 1
          birthday_query = birthday_query.or(profiles.where(birth_date: birthday.all_month))
        end

        profiles = birthday_query
      end

      if created_at.present?
        date_start = created_at.fetch(:date_start)
        date_end   = created_at.fetch(:date_end, nil)

        date_range = if date_end.blank?
                       Time.zone.parse(date_start).all_day
                     else
                       Time.zone.parse(date_start).beginning_of_day..Time.zone.parse(date_end).end_of_day
                     end

        profiles = profiles.where(created_at: date_range)
      end

      profiles
    end

    def profiles_output(profiles, query)
      return "Failure: No matching #{Provider.t(:term)} record found" if profiles.none?

      output = profiles.filter_map do |pro|
        next if pro.respond_to?(:neighbor_distance) && pro.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

        pro.to_string_json_ai
      end.join("\n\n")

      return "Failure: Improve #{query} to refine better matching results" if profiles.any? && output.blank?

      return "Failure: No matching #{Provider.t(:term)} record found" if output.blank?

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
        description: "#{Provider.t(:code)}",
        required: true

      property :name,
        type: "string",
        description: "#{Provider.t(:full_name)}",
        required: true
      property :age,
        type: "integer",
        description: "#{Provider.t(:age)}",
        required: false
      property :email,
        type: "string",
        description: "#{Provider.t(:email)}",
        required: false
      property :phone,
        type: "string",
        description: "#{Provider.t(:msisdn)}",
        required: false
      property :address,
        type: "string",
        description: "#{Provider.t(:full_address)}",
        required: false
      property :birth_date,
        type: "string",
        description: "string date time in ISO8601 format, customer's #{Provider.t(:birth_date)}",
        required: false
    end

    def update(code:, name: nil, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
      pro = Profile.browse.find_by!(code: code)

      {
        name: name,
        age: age,
        full_address: address,
        email: email,
        msisdn: phone,
        birth_date: birth_date
      }.each do |attr, value|
        next if value.blank?

        pro.send(:"#{attr}=", value)
      end

      if pro.valid? && pro.save
        "Success: Customer updated #{pro.to_string_json_ai}"
      else
        "Failure: #{pro.errors.full_messages.to_sentence}"
      end
    rescue ActiveRecord::RecordNotFound
      "Failure: #{Provider.t(:term)} #{Provider.t(:code)} #{code} does not exists"
    end
  end
end
