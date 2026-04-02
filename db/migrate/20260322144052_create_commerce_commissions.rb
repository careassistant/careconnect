# frozen_string_literal: true

class CreateCommerceCommissions < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_commissions do |t|
      t.belongs_to :recipient, polymorphic: true, index: {where: "recipient_id IS NOT NULL"} # Customer / Provider
      t.belongs_to :invoice, null: false, foreign_key: {to_table: :commerce_invoices} # source inbound invoice

      t.string :status, null: false, default: "pending", index: true
      t.string :direction, null: false, index: true

      t.integer :commission_rate, null: false # percentage stored as integer e.g. 15 = 15%
      t.monetize :base_amount
      t.monetize :commission_amount
      t.monetize :tip_amount

      t.datetime :completed_at
      t.datetime :cancelled_at
      t.datetime :invoiced_at

      t.timestamps
    end

    create_table :commerce_commission_payouts do |t|
      t.belongs_to :commission, null: false, foreign_key: {to_table: :commerce_commissions}, index: true
      t.belongs_to :invoice, null: false, foreign_key: {to_table: :commerce_invoices}, index: true # outbound invoice
      t.monetize :amount

      t.timestamps
    end
  end
end
