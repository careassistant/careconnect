# frozen_string_literal: true

class AddManualColumnsToCommerceCommissions < ActiveRecord::Migration[8.0]
  def change
    add_column :commerce_commissions, :manual, :boolean, default: false, null: false
    add_column :commerce_commissions, :note, :string
    add_column :commerce_commissions, :earned_on, :date
    add_index :commerce_commissions, :manual
  end
end
