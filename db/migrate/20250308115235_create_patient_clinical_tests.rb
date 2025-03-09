# frozen_string_literal: true

class CreatePatientClinicalTests < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_clinical_tests, id: :uuid do |t|
      t.belongs_to :account, type: :uuid

      t.string :name
      t.text :summary

      t.timestamps
    end
  end
end
