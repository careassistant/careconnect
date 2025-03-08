# frozen_string_literal: true

class CreatePatientJournals < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_journals, id: :uuid do |t|
      t.text :entry

      t.timestamps
    end
  end
end
