# frozen_string_literal: true

class CreateCatalogServices < ActiveRecord::Migration[8.0]
  def change
    create_table :catalog_services do |t|
      t.string :name
      t.string :code, index: true
      t.string :slug, index: { where: 'slug IS NOT NULL', unique: true }
      t.text   :description

      t.integer :status, index: true

      # -- semantic search --
      t.vector :embedding, limit: 1024 # dimensions
      t.index :embedding, using: :ivfflat, opclass: :vector_cosine_ops

      t.monetize :price, default: 0.0 # product/service
      t.datetime :deleted_at
      t.timestamps
    end
  end
end
