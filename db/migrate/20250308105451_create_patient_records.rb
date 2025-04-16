# frozen_string_literal: true

class CreatePatientRecords < ActiveRecord::Migration[8.0]
  def change
    # it needs to be uuid, Patient::Record is not public model
    # we should be able to copy/sync record between tenant
    create_table :patient_records, id: :uuid do |t|
      t.belongs_to :account

      t.string :code
      t.string :name
      t.string :first_name
      t.string :last_name
      t.string :middle_name
      t.string :name_prefix
      t.string :name_suffix
      t.integer :gender
      t.integer :civil_status

      t.integer :age
      t.string :email, index: true
      t.string :msisdn, index: true
      t.string :address_line_1, null: true
      t.string :address_line_2, null: true
      t.string :state, null: true
      t.string :city, null: true
      t.string :zipcode, null: true
      t.string :country_code, limit: 3, null: true

      t.string :citizenship
      t.date :birth_date

      t.string :locale, default: "en"
      t.string :timezone, default: "Asia/Manila"
      t.timestamps

      t.vector :embedding, limit: 1024 # dimensions

      t.index :code, unique: true
      t.index :embedding, using: :ivfflat, opclass: :vector_cosine_ops
      t.index :created_at
      t.index :updated_at
      t.index :birth_date
    end
  end
end
