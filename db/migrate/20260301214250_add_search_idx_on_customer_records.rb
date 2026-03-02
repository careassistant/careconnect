# frozen_string_literal: true

class AddSearchIdxOnCustomerRecords < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
      CREATE INDEX customer_records_search_idx ON customer_records
      USING bm25 (id, name, email, msisdn, address_line_1, address_line_2, state, city, country_code)
      WITH (key_field = 'id');
    SQL
  end

  def down
    execute "DROP INDEX IF EXISTS customer_records_search_idx CASCADE;"
  end
end
