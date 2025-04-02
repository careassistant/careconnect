# frozen_string_literal: true

class CreateOrganizations < ActiveRecord::Migration[8.0]
  def change
    create_table :organizations do |t|
      t.string :name
      t.string :tenant_name, index: true
      t.integer :plan, index: true
      t.integer :status, index: true
      t.integer :addons, null: false, default: 0, limit: 8, index: true
      t.text :summary
      t.text :details

      t.string :locale, default: "en"
      t.string :timezone, default: "Asia/Manila"

      t.jsonb :features, default: nil

      t.timestamps
    end
  end
end
