# frozen_string_literal: true

class AddCommissionFieldsToCatalogItems < ActiveRecord::Migration[8.0]
  def change
    %i[catalog_services catalog_products].each do |table|
      change_table table do |t|
        t.integer :commission_rate, null: false, default: 0     # 0–100 integer percentage
        t.integer :max_commission_rate, null: false, default: 40 # 0–100 integer percentage, cap
      end
    end
  end
end
