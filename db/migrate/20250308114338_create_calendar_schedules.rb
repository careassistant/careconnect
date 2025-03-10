# frozen_string_literal: true

class CreateCalendarSchedules < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_schedules, id: :uuid do |t|
      t.belongs_to :owner, type: :uuid, polymorphic: true
      t.integer :status, index: true
      t.integer :occurrence, index: true

      t.string :title
      t.text :description

      t.text :rrule

      t.datetime :starts_at
      t.datetime :ends_at

      t.timestamps

      t.index :starts_at
      t.index :ends_at
    end
  end
end
