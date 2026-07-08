# frozen_string_literal: true

module ReAct
  module Tools
    class MarkProviderUnavailable < Domain::Ports::Tool
      include Dry::Monads[:result]
      include Broadcasts

      def name = "mark_provider_unavailable"

      def description
        "Mark a provider unavailable for a day (absent, sick, or emergency leave). They will not " \
          "receive customers that day and forfeit the daily commission guarantee."
      end

      def confirmable? = true

      def schema
        {
          provider_code: {type: :string, description: "Provider code", required: true},
          reason: {
            type: :string,
            description: "One of: #{Calendar::Schedule::ABSENCE_TITLES.keys.join(", ")}",
            required: true
          },
          date: {type: :string, description: "ISO date (YYYY-MM-DD); defaults to today"}
        }
      end

      def confirmation_message(args)
        provider = find_provider(args["provider_code"])
        reason   = valid_reason(args["reason"])
        return super unless provider && reason

        Provider::Profile.t(
          :unavailable_confirmation,
          provider: provider.full_name,
          reason: Calendar::Schedule::ABSENCE_TITLES[reason],
          date: resolve_date(args["date"])
        )
      rescue Date::Error
        super
      end

      def preflight(args)
        unless valid_reason(args["reason"])
          allowed = Calendar::Schedule::ABSENCE_TITLES.keys.join(", ")
          return "invalid reason '#{args["reason"]}' — must be one of: #{allowed}"
        end
        return if find_provider(args["provider_code"])

        "no provider found for code '#{args["provider_code"]}'"
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, provider_code:, reason:, date: nil)
        reason_key = valid_reason(reason)
        unless reason_key
          allowed = Calendar::Schedule::ABSENCE_TITLES.keys.join(", ")
          return Failure[:tool_error, "invalid reason '#{reason}' — must be one of: #{allowed}"]
        end

        provider = find_provider(provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        on = resolve_date(date)
        Calendar::Schedule.mark_unavailable!(provider:, reason: reason_key, date: on)
        broadcast_provider(provider)

        Success(
          {
            provider_code: provider.code,
            reason: reason_key.to_s,
            date: on.iso8601,
            summary: "Marked #{provider.full_name} (#{provider.code}) " \
                     "#{Calendar::Schedule::ABSENCE_TITLES[reason_key]} on #{on.iso8601}"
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

      def valid_reason(reason)
        key = reason.to_s.downcase.to_sym
        Calendar::Schedule::ABSENCE_TITLES.key?(key) ? key : nil
      end

      def resolve_date(date)
        date.present? ? Date.parse(date) : Date.current
      end
    end
  end
end
