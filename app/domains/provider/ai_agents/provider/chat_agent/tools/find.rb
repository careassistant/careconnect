# frozen_string_literal: true

module Provider
  module ChatAgent::Tools # rubocop:disable Style/ClassAndModuleChildren
    class Find < Assistant::BaseTool
      description "Finds existing #{Provider.t(:term)} information"

      PROVIDER_FIND_LIMIT = 20

      params do  # the params DSL is only available in v1.9+. older versions should use the param helper instead
        string :code, description: Provider.t(:code).to_s, required: false
        string :name, description: Provider.t(:full_name).to_s, required: false
        string :birth_date,
          description: "string date time in ISO8601 format, " \
                       "query when was the #{Provider.t(:term)} #{Provider.t(:birth_date)}",
          required: false

        object :created_at,
          description: "An object of date range criteria for #{Provider.t(:term)} #{Provider.t(:created_at)}",
          required: false do
          string :date_start, description: "string starting date time in ISO8601 format"
          string :date_end, description: "string ending date time in ISO8601 format", required: false
        end
      end

      def execute(code: nil, name: nil, created_at: nil, birth_date: nil)
        profiles = Profile.browse

        if [code, name, created_at, birth_date].compact.blank?
          profiles = profiles.joins(:working_hours)
            .merge(Calendar::WorkingHour.available_on(datetime: Time.zone.now))
            .distinct
        end

        profiles = search_profiles_by_date(created_at:, birth_date:) if [created_at, birth_date].compact.present?

        query = [name].join(" ").strip

        profiles = profiles.where(code: code) if code.present?
        if query.present?
          profiles = profiles.hybrid_search(query, match: %w[name])
        end

        profiles_output(profiles.limit(PROVIDER_FIND_LIMIT), query)
      rescue => e
        {tool: self.name, error: e.message}
      end

      def profiles_output(profiles, query)
        return "Failure: No matching #{Provider.t(:term)} record found" if profiles.none?

        output = profiles.filter_map do |pro|
          next if pro.respond_to?(:neighbor_distance) && pro.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

          pro.to_string_toon_ai
        end.join("\n\n")

        return "Failure: Improve #{query} to refine better matching results" if profiles.any? && output.blank?

        return "Failure: No matching #{Provider.t(:term)} record found" if output.blank?

        [
          "Success:",
          output
        ].join("\n")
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
          date_start = created_at.fetch("date_start")
          date_end   = created_at.fetch("date_end", nil)

          date_range = if date_end.blank?
                         Time.zone.parse(date_start).all_day..
                       else
                         Time.zone.parse(date_start).beginning_of_day..Time.zone.parse(date_end).end_of_day
                       end

          profiles = profiles.where(created_at: date_range)
        end

        profiles
      end
    end
  end
end
