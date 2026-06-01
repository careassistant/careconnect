# frozen_string_literal: true

class AddCurrencyToOrganizations < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations, :currency, :string, default: "PHP", null: false
  end
end
