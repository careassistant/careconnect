# frozen_string_literal: true

class CreateCalendarEvents < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_events do |t|
      t.belongs_to :owner, polymorphic: true
      t.integer :status, index: true

      t.string :title
      t.text :description

      t.datetime :starts_at
      t.datetime :ends_at

      t.timestamps

      t.index [:starts_at, :ends_at]
    end
  end
end
