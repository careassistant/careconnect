# frozen_string_literal: true

module Assistant
  module Tools
    class FindProvider < RubyLLM::Tool
      description "Look up providers by name or code. Returns availability status."
      param :query,
        type: :string,
        required: true,
        desc: "provider name fragment or code"

      def self.read? = true

      def self.write? = false

      def execute(query:)
        records = Provider::Profile.hybrid_search(query, match: "name", limit: 5)
        return {error: "no_matches"} if records.empty?

        {matches: records.map { |p| payload(p) }}
      end

      private

      def payload(provider)
        in_session_event = current_in_session_event(provider)
        {
          id: provider.id,
          code: provider.code,
          full_name: provider.full_name,
          currently_busy: in_session_event.present?,
          next_free_at: in_session_event&.ends_at&.iso8601
        }
      end

      def current_in_session_event(provider)
        provider.bookings.status_in_session.order(:ends_at).first
      rescue => e
        Rails.logger.warn("[FindProvider] busy-check failed: #{e.class}: #{e.message}")
        nil
      end
    end
  end
end
