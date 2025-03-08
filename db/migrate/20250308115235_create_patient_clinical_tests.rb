# frozen_string_literal: true

class CreatePatientClinicalTests < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_clinical_tests, id: :uuid do |t|
      t.string :name

      t.timestamps
    end
  end
end
