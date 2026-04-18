# frozen_string_literal: true

class CreateCommercePayments < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_payments do |t|
      t.string :method, index: true
      t.string :status, index: true

      t.monetize :tendered
      t.monetize :change
      t.monetize :amount
      t.belongs_to :invoice

      t.string :description
      t.datetime :completed_at
      t.datetime :cancelled_at
      t.datetime :failed_at

      t.timestamps
    end
  end
end
