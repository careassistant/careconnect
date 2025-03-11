# frozen_string_literal: true

class CreateIdentities < ActiveRecord::Migration[8.0]
  def change
    create_table :identities do |t|
      t.belongs_to :user, polymorphic: true

      t.integer :medium
      t.string :identifier

      t.timestamps null: false

      t.index [ :medium, :identifier ], unique: true
      # t.index [ :user_id ]
    end
  end
end
