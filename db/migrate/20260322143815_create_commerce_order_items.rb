# frozen_string_literal: true

class CreateCommerceOrderItems < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_order_items do |t|

      t.monetize :base_amount # used for percentage
      t.monetize :unit_price
      t.monetize :amount

      t.string :kind, index: true
      t.string :direction, index: true
      t.string :amount_type

      t.belongs_to :order
      t.belongs_to :catalog_item, polymorphic: true, index: { where: "catalog_item_id IS NOT NULL" } # catalog/service,product

      t.string :description
      t.integer  :unit_qty

      t.timestamps
    end
  end
end
