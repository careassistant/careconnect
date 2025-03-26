# frozen_string_literal: true

class CreateOrgAffiliation < ActiveRecord::Migration[8.0]
  def change
    create_table :org_affiliations do |t|
      t.belongs_to :account
      t.belongs_to :organization
      t.integer :roles, null: false, default: 0, limit: 8, index: true
      t.datetime :switched_at

      t.timestamps
    end
  end
end
