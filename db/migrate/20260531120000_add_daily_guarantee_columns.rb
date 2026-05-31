# frozen_string_literal: true

class AddDailyGuaranteeColumns < ActiveRecord::Migration[8.0]
  def change
    add_monetize(
      :provider_profiles,
      :daily_guarantee_minimum,
      amount: {default: 500_00, null: false},
      currency: {default: "PHP", null: false}
    )

    add_column :commerce_commissions, :guarantee, :boolean, default: false, null: false
    add_index :commerce_commissions, :guarantee
  end
end
