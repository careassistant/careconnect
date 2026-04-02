# frozen_string_literal: true

class SearchableCatalogProductsAndServices < ActiveRecord::Migration[8.0]
  def up
    add_index(
      :catalog_products,
      %w[id name description],
      name: "catalog_products_search_idx",
      using: :bm25,
      with: { key_field: "id" }
    )

    add_index(
      :catalog_services,
      %w[id name description],
      name: "catalog_services_search_idx",
      using: :bm25,
      with: { key_field: "id" }
    )
  end

  def down
    execute "DROP INDEX IF EXISTS catalog_products_search_idx CASCADE;"
    execute "DROP INDEX IF EXISTS catalog_services_search_idx CASCADE;"
  end
end
