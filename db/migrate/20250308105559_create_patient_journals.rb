# frozen_string_literal: true

class CreatePatientJournals < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_journals, type: :uuid do |t|
      t.belongs_to :record, type: :uuid

      t.text :entry
      t.integer :status, index: true

      t.timestamps
    end
  end
end
