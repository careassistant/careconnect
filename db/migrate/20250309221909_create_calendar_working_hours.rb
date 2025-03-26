# frozen_string_literal: true

class CreateCalendarWorkingHours < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_working_hours do |t|
      t.belongs_to :owner, polymorphic: true

      t.integer :wday, index: true
      t.integer :opening, index: true
      t.integer :closing, index: true
      t.integer :slots, default: 30
      t.string :timezone, default: "Asia/Manila"

      t.timestamps
    end
  end
end
