# frozen_string_literal: true

class CreateCalendarAttendees < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_attendees, id: :uuid do |t|
      t.belongs_to :event, type: :uuid
      t.belongs_to :participant, type: :uuid, polymorphic: true

      t.string :role

      t.timestamps
    end
  end
end
