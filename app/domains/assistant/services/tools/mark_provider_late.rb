# frozen_string_literal: true

module Assistant
  module Tools
    class MarkProviderLate < Base
      description "Flag a provider as late (tardy) for a day. " \
                  "A late day disqualifies that provider's daily commission guarantee."
      param :provider_code, type: :string, required: true, desc: "provider code (e.g. P-ABC1)"
      param :date, type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(provider_code:, date: nil)
        provider = Provider::Profile.find_by(code: provider_code)
        return {error: "provider_not_found"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Event.mark_late!(provider: provider, date: on)
        broadcast_providers provider

        {
          provider: provider.code,
          date: on.iso8601,
          summary: "Marked #{provider.full_name} (#{provider.code}) late on #{on.iso8601}"
        }
      rescue Date::Error
        {error: "invalid_date", message: "Could not parse date '#{date}'"}
      rescue ActiveRecord::RecordInvalid => e
        {error: "invalid", message: e.message}
      end
    end
  end
end
