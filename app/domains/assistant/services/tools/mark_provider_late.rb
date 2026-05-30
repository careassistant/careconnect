# frozen_string_literal: true

module Assistant
  module Tools
    class MarkProviderLate < Base
      description "Flag a provider as late (tardy) for a day. " \
                  "A late day disqualifies that provider's daily commission guarantee."
      param :query, type: :string, required: true, desc: "provider name fragment or code"
      param :date, type: :string, required: false, desc: "ISO date (YYYY-MM-DD); defaults to today"

      def self.read?    = false
      def self.write?   = true
      def self.trusted? = false

      def execute(query:, date: nil)
        provider = Provider::Profile.hybrid_search(query, match: "name", limit: 1).first
        return {error: "no_matches"} if provider.nil?

        on = date.present? ? Date.parse(date) : Date.current
        Calendar::Event.mark_late!(provider: provider, date: on)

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
