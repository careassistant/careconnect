# frozen_string_literal: true

module WorkingHourSchedule
  # Decides whether an event's whole starts_at...ends_at interval conflicts
  # with the owner's schedule. Non-slot conflicts (all-day late markers,
  # multi-hour blocks) block any overlap. Slot-sized conflicts are
  # capacity-aware: slot events legitimately stack, so they only block while
  # their working-hour block is at slot capacity — and never veto an
  # in_session save, since a starting session is drawn from the very slot
  # events it overlaps.
  class ScheduleConflicts < ApplicationBase
    option :owner
    option :event

    def blocked?
      return true if beyond_horizon?

      slot_conflicts, hard_conflicts = conflicts.partition(&:slot?)

      return true if hard_conflicts.any?
      return false if slot_conflicts.none? || event.status_in_session?
      return true unless event.slot?

      # Only exhausted capacity blocks. Other failures (conflict outside the
      # owner's current working hours, horizon) mean capacity is undefined
      # there, not full.
      slot_conflicts.map(&:starts_at).uniq.any? do |datetime|
        slot_availability.call(datetime, exclude: event.id) in Failure[:scheduled_slot_limit, *]
      end
    end

    private

    def beyond_horizon?
      event.ends_at >= owner.feature_flags.max_future_date.beginning_of_day
    end

    def conflicts
      scope = owner.events.schedule_blocking.overlapping(event.starts_at, event.ends_at).browse
      scope = scope.where.not(id: event.id) if event.id
      scope.to_a
    end

    def slot_availability
      @slot_availability ||= SlotAvailability.new(owner: owner)
    end
  end
end
