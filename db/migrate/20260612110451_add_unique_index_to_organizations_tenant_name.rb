# frozen_string_literal: true

class AddUniqueIndexToOrganizationsTenantName < ActiveRecord::Migration[8.0]
  def change
    remove_index :organizations, :tenant_name
    add_index :organizations, :tenant_name, unique: true
  end
end
