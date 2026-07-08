# frozen_string_literal: true

module ReAct
  module Tools
    class FindProvider < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "find_provider"
      def description = "Look up providers by name or code. Returns availability status."

      def schema
        {query: {type: :string, description: "provider name fragment or code", required: true}}
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, query:)
        if (provider = find_by_code(query))
          return Success({matches: [payload(provider)]})
        end

        records = Provider::Profile.hybrid_search(query, match: "name", limit: 5)
        return Failure[:tool_error, "no matches for provider '#{query}'"] if records.empty?

        Success({matches: records.map { |p| payload(p) }})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def find_by_code(query)
        code = query.to_s.strip
        return nil if code.blank?

        Provider::Profile.find_by(code:)
      end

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
        Rails.logger.warn("[ReAct::Tools::FindProvider] busy-check failed: #{e.class}: #{e.message}")
        nil
      end
    end
  end
end
