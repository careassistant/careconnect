# frozen_string_literal: true

class AddSearchIdxOnCustomerRecords < ActiveRecord::Migration[8.0]
  def up
    add_index(
      :customer_records,
      %w[id name email msisdn address_line_1 address_line_2 state city country_code],
      name: "customer_records_search_idx",
      using: :bm25,
      with: { key_field: "id" }
    )
  end

  def down
    execute "DROP INDEX IF EXISTS customer_records_search_idx CASCADE;"
  end
end
