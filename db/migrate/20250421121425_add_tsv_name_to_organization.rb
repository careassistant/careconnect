# frozen_string_literal: true

class AddTsvNameToOrganization < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations, :tsv_name, :tsvector
    add_index :organizations, :tsv_name, using: :gin
  end
end
