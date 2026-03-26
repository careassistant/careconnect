# frozen_string_literal: true

class CreateCommerceInvoices < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_invoices do |t|
      t.monetize :subtotal
      t.monetize :total

      t.string :status, index: true
      t.string :direction, index: true

      t.belongs_to :recipient, polymorphic: true, index: { where: "recipient_id IS NOT NULL" } # defaults to recipient
      t.belongs_to :cashier, index: { where: "cashier_id IS NOT NULL" } # branch owner of the invoice
      t.belongs_to :billing_address, index: { where: "billing_address_id IS NOT NULL" }

      t.string :sequence_number, index: { where: "sequence_number is NOT NULL" }
      t.string :reference, index: { where: "reference is NOT NULL" }

      t.integer :position # acts_as_list
      t.timestamps
    end
  end
end
