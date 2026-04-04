# frozen_string_literal: true

class CreateCommerceCashiers < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_cashiers do |t|
      t.string :state, index: true
      t.belongs_to :branch
      t.belongs_to :account

      t.monetize :opening_cash
      t.monetize :closing_cash

      t.monetize :orders_total
      t.monetize :invoices_total

      t.index [:created_at]
      t.timestamps
    end
  end
end
