# frozen_string_literal: true

module Assistant
  module Tools
    class MarkProviderUnavailable < Base
      description "Mark a provider unavailable for a day (absent, sick, or emergency leave). " \
                  "They will not receive customers that day and forfeit the daily commission guarantee."
      param :provider_code, type: :string, required: true, desc: "provider code (e.g. P-ABC1)"
      param :reason, type: :string, required: true, desc: "one of: absent, sick, emergency_leave"
      param :date, type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(provider_code:, reason:, date: nil)
        reason_key = reason.to_s.downcase.to_sym
        unless Calendar::Schedule::ABSENCE_TITLES.key?(reason_key)
          return {error: "invalid_reason", allowed: Calendar::Schedule::ABSENCE_TITLES.keys.map(&:to_s)}
        end

        provider = Provider::Profile.find_by(code: provider_code)
        return {error: "provider_not_found"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Schedule.mark_unavailable!(provider: provider, reason: reason_key, date: on)
        broadcast_providers provider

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
