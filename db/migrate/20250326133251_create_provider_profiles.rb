# frozen_string_literal: true

class CreateProviderProfiles < ActiveRecord::Migration[8.0]
  def change
    create_table :provider_profiles do |t|
      t.belongs_to :organization

      t.integer :status, index: true
      t.integer :roles, null: false, default: 0, limit: 8, index: true

      t.string :name
      t.string :first_name
      t.string :last_name
      t.string :middle_name
      t.string :name_prefix
      t.string :name_suffix
      t.integer :gender

      t.date :birth_date

      t.string :locale, default: "en"
      t.string :timezone, default: "Asia/Manila"

      t.timestamps

      t.vector :embedding, limit: 1024 # dimensions
      t.tsvector :tsv_name

      t.index :embedding, using: :hnsw, opclass: :vector_cosine_ops
      t.index :tsv_name, using: :gin
    end
  end
end
