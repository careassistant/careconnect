# frozen_string_literal: true

class AddDefaultStatusToProviderProfiles < ActiveRecord::Migration[8.0]
  def change
    change_column_default :provider_profiles, :status, from: nil, to: 0
    change_column_null :provider_profiles, :status, false, 0
  end
end
