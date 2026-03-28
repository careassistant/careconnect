# frozen_string_literal: true

class CreateCatalogProducts < ActiveRecord::Migration[8.0]
  def change
    create_table :catalog_products do |t|
      t.string :name
      t.string :code, index: true
      t.string :slug, index: { where: 'slug IS NOT NULL', unique: true }
      t.text   :description

      t.integer :status, index: true

      t.integer :unit_value, default: 1
      t.string :unit_type, default: 'pcs' # box/kg/liters

      # -- inventory --
      t.string  :sku,                 null: false
      t.integer :stock_count,         null: false, default: 0
      t.boolean :track_inventory,     null: false, default: true
      t.integer :low_stock_threshold,              default: 5

      # -- physical attributes --
      t.decimal :weight_value,      precision: 8, scale: 3
      t.string  :weight_unit,       default: "kg"

      # -- semantic search --
      t.vector :embedding, limit: 1024 # dimensions
      t.index :embedding, using: :ivfflat, opclass: :vector_cosine_ops

      t.monetize :price, default: 0.0
      t.datetime :deleted_at
      t.timestamps
    end
  end
end
