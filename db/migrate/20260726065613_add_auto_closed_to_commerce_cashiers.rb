# frozen_string_literal: true

class AddAutoClosedToCommerceCashiers < ActiveRecord::Migration[8.0]
  def change
    add_column :commerce_cashiers, :auto_closed, :boolean, null: false, default: false
    change_column_null :commerce_cashiers, :closing_cash_cents, true
  end
end
