# frozen_string_literal: true

module WorkingHourSchedule
  # Shared computation behind the ReAct and legacy Assistant booking-agent
  # "list open slots for a provider on a date" tools, and the
  # API::Providers::AvailableSlotsController JSON endpoint. Hourly candidate
  # slots within the owner's working-hour blocks for that weekday, filtered
  # to open capacity via WorkingHourSchedule#booked_slot_availability.
  class AvailableSlots < ApplicationBase
    option :owner
    option :date

    def call
      working_hours = owner.working_hours.where(wday: date.wday)
      return [] if working_hours.none?

      working_hours.flat_map { |working_hour| open_slots_for(working_hour) }
    end

    private

    def open_slots_for(working_hour)
      (working_hour.opening...working_hour.closing).filter_map do |hour|
        candidate = date.in_time_zone.change(hour:)
        candidate.iso8601 if owner.events.booked_slot_availability(candidate).success?
      end
    end
  end
end
