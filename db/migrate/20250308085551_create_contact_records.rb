# frozen_string_literal: true

class CreateContactRecords < ActiveRecord::Migration[8.0]
  def change
    create_table :contact_records, id: :uuid do |t|
      t.string :type, index: true
      t.string :identity, index: true

      t.string :title
      t.boolean :primary

      t.string :address_line_1, null: true
      t.string :address_line_2, null: true
      t.string :state, null: true
      t.string :city, null: true
      t.string :zipcode, null: true
      t.string :country_code, limit: 3, null: true
      t.float :lat, default: nil, null: true
      t.float :lng, default: nil, null: true

      t.belongs_to :owner, type: :uuid, polymorphic: true
      t.timestamps
    end

    add_index :contact_records, [:type, :owner_type, :identity], name: :index_on_contact_records_polymorphic_identity
    add_index :contact_records, [:type, :owner_type, :owner_id], name: :index_on_contact_records_polymorphic_id
    add_index :contact_records, [:type, :owner_type, :owner_id, :primary], name: :index_on_contact_records_polymorphic_primary
  end
end
