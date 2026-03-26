# frozen_string_literal: true

class CreateCommerceCommissions < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_commissions do |t|
      t.belongs_to :recipient, polymorphic: true, index: { where: "recipient_id IS NOT NULL" } # Customer / Provider
      t.belongs_to :invoice
      t.belongs_to :order

      t.string :status, index: true
      t.string :direction, index: true

      t.integer :commission_rate # percentage * 100
      t.monetize :base_amount
      t.monetize :commission_amount

      t.datetime :completed_at
      t.datetime :cancelled_at
      t.datetime :refunded_at
      t.datetime :invoiced_at

      t.timestamps
    end
  end
end
