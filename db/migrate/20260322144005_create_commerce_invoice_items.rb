# frozen_string_literal: true

class CreateCommerceInvoiceItems < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_invoice_items do |t|
      t.monetize :amount

      t.string :kind, index: true
      t.string :direction, index: true

      t.belongs_to :invoice
      t.belongs_to :reference, polymorphic: true, index: { where: "reference_id IS NOT NULL" } # order/commission

      t.string :description

      t.timestamps
    end
  end
end
