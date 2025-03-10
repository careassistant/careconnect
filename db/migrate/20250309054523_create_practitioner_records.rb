# frozen_string_literal: true

class CreatePractitionerRecords < ActiveRecord::Migration[8.0]
  def change
    create_table :practitioner_records, id: :uuid do |t|
      t.belongs_to :organization, type: :uuid
      t.belongs_to :account, type: :uuid

      t.integer :role, index: true

      t.string :name
      t.string :first_name
      t.string :last_name
      t.string :middle_name
      t.string :name_prefix
      t.string :name_suffix
      t.integer :gender

      t.string :citizenship
      t.date :birth_date

      t.string :locale, default: 'en'
      t.string :timezone, default: 'Asia/Manila'

      t.text :summary
      t.text :details

      t.timestamps
    end
  end
end
