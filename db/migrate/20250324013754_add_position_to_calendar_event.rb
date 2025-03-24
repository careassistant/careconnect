# frozen_string_literal: true

class AddPositionToCalendarEvent < ActiveRecord::Migration[8.0]
  def change
    add_column :calendar_events, :position, :integer
    add_column :calendar_events, :list_date, :date
    add_index :calendar_events, :list_date
  end
end
