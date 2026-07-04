# frozen_string_literal: true

module Assistant
  class BookingAgent
    module Tools
      class ListAvailableSlots < Assistant::Tools::Base
        description "List open appointment slots for a provider on a given date. " \
                    "Use before book_appointment when no specific time was named."
        param :provider_code, type: :string, required: true, desc: "Provider code (e.g. PABC1)"
        param :date, type: :string, required: true, desc: "ISO8601 date to check (e.g. 2026-07-14)"

        def self.read?  = true
        def self.write? = false

        def execute(provider_code:, date:)
          provider = Provider::Profile.find_by(code: provider_code)
          return {error: "provider_not_found"} unless provider

          parsed_date = parse_date(date)
          return {error: "invalid_date"} unless parsed_date

          working_hours = provider.working_hours.where(wday: parsed_date.wday)
          return {error: "no_working_hours", date: parsed_date.iso8601} if working_hours.none?

          slots = working_hours.flat_map { |wh| open_slots_for(provider, parsed_date, wh) }
          return {error: "no_slots_available", date: parsed_date.iso8601} if slots.empty?

          {provider_code: provider.code, date: parsed_date.iso8601, slots: slots.first(10)}
        end

        private

        def parse_date(value)
          Date.parse(value)
        rescue ArgumentError, TypeError
          nil
        end

        def open_slots_for(provider, date, working_hour)
          (working_hour.opening...working_hour.closing).filter_map do |hour|
            candidate = date.in_time_zone.change(hour: hour)
            candidate.iso8601 if provider.events.booked_slot_availability(candidate).success?
          end
        end
      end
    end
  end
end
