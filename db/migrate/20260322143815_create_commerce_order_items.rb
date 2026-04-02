# frozen_string_literal: true

class CreateCommerceOrderItems < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_order_items do |t|

      t.monetize :base_amount # used for percentage
      t.monetize :unit_price
      t.monetize :amount

      t.string :kind, null: false, default: "service", index: true
      t.string :direction, null: false, index: true
      t.string :amount_type, null: false, default: "fixed"

      t.belongs_to :order, null: false, foreign_key: { to_table: :commerce_orders }
      t.belongs_to :catalog_item, polymorphic: true, index: { where: "catalog_item_id IS NOT NULL" } # catalog/service,product

      t.string :description
      t.integer  :unit_qty, null: false, default: 1

      t.timestamps
    end
  end
end
