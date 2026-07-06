# frozen_string_literal: true

module ReAct
  module Tools
    class ListAvailableSlots < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_available_slots"

      def description
        "List open appointment slots for a provider on a given date. Use before " \
          "book_appointment when no specific time was named."
      end

      def schema
        {
          provider_code: {type: :string, description: "Provider code (e.g. PABC1)", required: true},
          date: {type: :string, description: "ISO8601 date to check (e.g. 2026-07-14)", required: true}
        }
      end

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:, provider_code:, date:)
        provider = Provider::Profile.find_by(code: provider_code)
        return Failure[:tool_error, "no provider found for code '#{provider_code}'"] unless provider

        parsed_date = parse_date(date)
        return Failure[:tool_error, "'#{date}' is not a valid ISO8601 date"] unless parsed_date

        working_hours = provider.working_hours.where(wday: parsed_date.wday)
        return Failure[:tool_error, "provider has no working hours on #{parsed_date.iso8601}"] if working_hours.none?

        slots = working_hours.flat_map { |wh| open_slots_for(provider, parsed_date, wh) }
        return Failure[:tool_error, "no open slots for #{parsed_date.iso8601}"] if slots.empty?

        Success({provider_code: provider.code, date: parsed_date.iso8601, slots: slots.first(10)})
      end
      # rubocop:enable Lint/UnusedMethodArgument

      private

      def parse_date(value)
        Date.parse(value)
      rescue ArgumentError, TypeError
        nil
      end

      def open_slots_for(provider, date, working_hour)
        (working_hour.opening...working_hour.closing).filter_map do |hour|
          candidate = date.in_time_zone.change(hour:)
          candidate.iso8601 if provider.events.booked_slot_availability(candidate).success?
        end
      end
    end
  end
end
