# frozen_string_literal: true

class CreatePatientJournals < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_journals, id: :uuid do |t|
      t.belongs_to :record, type: :uuid

      t.text :entry
      t.integer :status, index: true

      t.vector :embedding, limit: 1024 # dimensions

      t.timestamps
    end
  end
end
