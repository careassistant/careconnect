# frozen_string_literal: true

class CreateCommerceInvoices < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_invoices do |t|
      t.monetize :subtotal
      t.monetize :total

      t.string :receipt_number, index: { unique: true }
      t.string :status, index: true
      t.string :direction, index: true

      t.belongs_to :recipient, polymorphic: true, index: { where: "recipient_id IS NOT NULL" } # defaults to recipient
      t.belongs_to :cashier, index: { where: "cashier_id IS NOT NULL" } # branch owner of the invoice
      t.belongs_to :billing_address, index: { where: "billing_address_id IS NOT NULL" }

      t.string :reference, index: { where: "reference IS NOT NULL" }

      t.integer :position # acts_as_list

      t.datetime :issued_at
      t.datetime :partially_paid_at
      t.datetime :paid_at
      t.datetime :void_at
      t.datetime :disputed_at
      t.datetime :written_off_at

      t.index :created_at
      t.timestamps
    end
  end
end
