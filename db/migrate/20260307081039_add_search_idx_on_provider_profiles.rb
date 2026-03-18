# frozen_string_literal: true

class AddSearchIdxOnProviderProfiles < ActiveRecord::Migration[8.0]
  def up
    add_index(
      :provider_profiles,
      %w[id name],
      name: "provider_profiles_search_idx",
      using: :bm25,
      with: { key_field: "id" }
    )
  end

  def down
    execute "DROP INDEX IF EXISTS provider_profiles_search_idx CASCADE;"
  end
end
