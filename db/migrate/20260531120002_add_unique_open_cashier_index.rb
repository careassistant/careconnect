# frozen_string_literal: true

class AddUniqueOpenCashierIndex < ActiveRecord::Migration[8.0]
  def change
    add_index :commerce_cashiers, :account_id,
      unique: true,
      where: "state = 'open'",
      name: "index_open_cashier_per_account"
  end
end
