# frozen_string_literal: true

class CreatePatientJournals < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_journals do |t|
      t.belongs_to :account

      t.text :entry
      t.integer :status

      t.timestamps
    end
  end
end
