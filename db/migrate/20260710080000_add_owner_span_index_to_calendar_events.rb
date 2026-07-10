# frozen_string_literal: true

# Supports the schedule-blocking overlap probe that runs on every
# Calendar::Event save: owner + (starts_at < X AND ends_at > Y).
class AddOwnerSpanIndexToCalendarEvents < ActiveRecord::Migration[8.0]
  def change
    add_index :calendar_events,
      [:owner_type, :owner_id, :starts_at, :ends_at],
      name: "index_calendar_events_on_owner_and_span"
  end
end
