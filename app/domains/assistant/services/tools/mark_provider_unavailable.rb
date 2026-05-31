# frozen_string_literal: true

module Assistant
  module Tools
    class MarkProviderUnavailable < Base
      description "Mark a provider unavailable for a day (absent, sick, or emergency leave). " \
                  "They will not receive customers that day and forfeit the daily commission guarantee."
      param :query, type: :string, required: true, desc: "provider name fragment or code"
      param :reason, type: :string, required: true, desc: "one of: absent, sick, emergency_leave"
      param :date, type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(query:, reason:, date: nil)
        reason_key = reason.to_s.downcase.to_sym
        unless Calendar::Schedule::ABSENCE_TITLES.key?(reason_key)
          return {error: "invalid_reason", allowed: Calendar::Schedule::ABSENCE_TITLES.keys.map(&:to_s)}
        end

        provider = Provider::Profile.hybrid_search(query, match: "name", limit: 1).first
        return {error: "no_matches"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Schedule.mark_unavailable!(provider: provider, reason: reason_key, date: on)

        {
          provider: provider.code,
          reason: reason_key.to_s,
          date: on.iso8601,
          summary: "Marked #{provider.full_name} (#{provider.code}) " \
                   "#{Calendar::Schedule::ABSENCE_TITLES[reason_key]} on #{on.iso8601}"
        }
      rescue Date::Error
        {error: "invalid_date", message: "Could not parse date '#{date}'"}
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end
    end
  end
end
