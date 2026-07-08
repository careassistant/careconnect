# frozen_string_literal: true

module ReAct
  module Tools
    class MarkProviderLate < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "mark_provider_late"

      def description
        "Flag a provider as late (tardy) for a day. A late day disqualifies that provider's " \
          "daily commission guarantee."
      end

      def confirmable? = true

      def schema
        {
          provider_code: {type: :string, description: "Provider code", required: true},
          date: {type: :string, description: "ISO date (YYYY-MM-DD); defaults to today"}
        }
      end

      def confirmation_message(args)
        provider = find_provider(args["provider_code"])
        return super unless provider

        Provider::Profile.t(:late_confirmation, provider: provider.full_name, date: resolve_date(args["date"]))
      rescue Date::Error
        super
      end

      def preflight(args)
        return if find_provider(args["provider_code"])

        "no provider found for code '#{args["provider_code"]}'"
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, provider_code:, date: nil)
        provider = find_provider(provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        on = resolve_date(date)
        Calendar::Event.mark_late!(provider:, date: on)
        broadcast_provider(provider)

        Success(
          {
            provider_code: provider.code,
            date: on.iso8601,
            summary: "Marked #{provider.full_name} (#{provider.code}) late on #{on.iso8601}"
          }
        )
      rescue Date::Error
        Failure[:tool_error, "could not parse date '#{date}'"]
      rescue ActiveRecord::RecordInvalid => e
        Failure[:tool_error, e.message]
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def find_provider(provider_code)
        Provider::Profile.find_by(code: provider_code)
      end

      def resolve_date(date)
        date.present? ? Date.parse(date) : Date.current
      end
    end
  end
end
