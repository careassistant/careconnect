# frozen_string_literal: true

class AddTsvFullNameToPatientRecord < ActiveRecord::Migration[8.0]
  def up
    add_column :patient_records, :tsv_name, :tsvector
    add_index :patient_records, :tsv_name, using: :gin

    execute <<-SQL
      CREATE TRIGGER tsvectorupdate BEFORE INSERT OR UPDATE
      ON patient_records FOR EACH ROW EXECUTE PROCEDURE
      tsvector_update_trigger(
        tsv_name, 'pg_catalog.english', name
      );
    SQL
  end

  def down
    execute <<-SQL
      DROP TRIGGER tsvectorupdate
      ON patient_records
    SQL

    remove_index :patient_records, :tsv_name
    remove_column :patient_records, :tsv_name
  end
end
