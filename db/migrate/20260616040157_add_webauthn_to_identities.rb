# frozen_string_literal: true

class AddWebauthnToIdentities < ActiveRecord::Migration[8.0]
  def change
    add_column :identities, :public_key, :string
    add_column :identities, :sign_count, :integer, default: 0
    add_column :identities, :device_name, :string
  end
end
