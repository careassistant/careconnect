# frozen_string_literal: true

class CreateCalendarAttendees < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_attendees do |t|
      t.belongs_to :event
      t.belongs_to :participant, polymorphic: true

      t.string :role

      t.timestamps
    end
  end
end
