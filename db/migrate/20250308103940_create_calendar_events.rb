# frozen_string_literal: true

class CreateCalendarEvents < ActiveRecord::Migration[8.0]
  def change
    create_table :calendar_events do |t|
      t.belongs_to :owner, polymorphic: true
      t.belongs_to :customer, polymorphic: true
      t.belongs_to :working_hour
      t.integer :status, index: true

      t.string :title
      t.text :description

      t.datetime :starts_at
      t.datetime :ends_at
      t.datetime :checkin_at

      # -- semantic search --
      t.vector :embedding, limit: 1024 # dimensions

      t.timestamps

      t.index [:starts_at, :ends_at]
      t.index [:created_at]
      t.index :embedding, using: :ivfflat, opclass: :vector_cosine_ops
    end
  end
end
