# frozen_string_literal: true

class AddCommissionModifierToProviderProfiles < ActiveRecord::Migration[8.0]
  def change
    add_column :provider_profiles, :commission_modifier, :integer, null: false, default: 0
  end
end
