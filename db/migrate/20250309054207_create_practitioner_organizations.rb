# frozen_string_literal: true

class CreatePractitionerOrganizations < ActiveRecord::Migration[8.0]
  def change
    create_table :practitioner_organizations, id: :uuid do |t|
      t.string :name
      t.text :summary
      t.text :details

      t.string :locale, default: 'en'
      t.string :timezone, default: 'Asia/Manila'

      t.timestamps
    end
  end
end
