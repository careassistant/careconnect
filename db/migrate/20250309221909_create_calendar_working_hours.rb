# frozen_string_literal: true

class CreateCalendarWorkingHours < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_working_hours do |t|
      t.belongs_to :owner, type: :uuid, polymorphic: true

      t.integer :wday
      t.integer :opening
      t.integer :closing
      t.integer :slots, default: 1
      t.string :timezone, default: 'Asia/Manila'

      t.timestamps
    end
  end
end
