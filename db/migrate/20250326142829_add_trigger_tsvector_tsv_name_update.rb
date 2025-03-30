# frozen_string_literal: true

class AddTriggerTsvectorTsvNameUpdate < ActiveRecord::Migration[8.0]
  def up
    %w[provider_profiles customer_records].each do |table|
      execute <<-SQL
        CREATE TRIGGER tsvectorupdate BEFORE INSERT OR UPDATE
        ON #{table} FOR EACH ROW EXECUTE PROCEDURE
        tsvector_update_trigger(
          tsv_name, 'pg_catalog.english', name
        );
      SQL
    end
  end

  def down
    %w[provider_profiles customer_record].each do |table|
      execute <<-SQL
        DROP TRIGGER tsvectorupdate
        ON #{table}
      SQL
    end
  end
end
