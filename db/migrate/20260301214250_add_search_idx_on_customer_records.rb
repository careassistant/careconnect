# frozen_string_literal: true

class AddSearchIdxOnCustomerRecords < ActiveRecord::Migration[8.0]
  def up
    execute <<~SQL
      CREATE INDEX customer_records_search_idx ON customer_records
      USING bm25 (id, name, email, msisdn, age, birth_date)
      WITH (key_field = 'id');
    SQL
  end

  def down
    execute "DROP INDEX IF EXISTS customer_records_search_idx;"
  end
end
