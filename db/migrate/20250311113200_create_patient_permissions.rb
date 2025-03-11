class CreatePatientPermissions < ActiveRecord::Migration[8.0]
  def change
    create_table :patient_permissions do |t|
      t.belongs_to :account
      t.belongs_to :record, type: :uuid
      t.belongs_to :provider, polymorphic: true
      t.integer :status, index: true
      t.datetime :requested_at
      t.datetime :granted_at
      t.datetime :revoked_at
      t.timestamps
    end
  end
end
