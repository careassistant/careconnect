# frozen_string_literal: true

class DropCareConnectV2EnabledFromOrganizations < ActiveRecord::Migration[8.0]
  def change
    remove_column :organizations, :care_connect_v2_enabled, :boolean,
                  default: false, null: false
  end
end
