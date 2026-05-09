# frozen_string_literal: true

class AddCareConnectV2EnabledToOrganizations < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations,
      :care_connect_v2_enabled,
      :boolean,
      default: false,
      null: false
  end
end
