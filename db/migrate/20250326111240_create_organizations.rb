# frozen_string_literal: true

class CreateOrganizations < ActiveRecord::Migration[8.0]
  def change
    create_table :organizations do |t|
      t.string :name
      t.text :summary
      t.text :details

      t.string :locale, default: "en"
      t.string :timezone, default: "Asia/Manila"

      t.jsonb :features, default: nil

      t.timestamps
    end
  end
end
