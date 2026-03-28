# frozen_string_literal: true

class CreateCommerceSequences < ActiveRecord::Migration[8.0]
  def up
    execute "CREATE SEQUENCE IF NOT EXISTS commerce_orders_receipt_numbers_seq"
    execute "CREATE SEQUENCE IF NOT EXISTS commerce_invoices_receipt_numbers_seq"
  end

  def down
    execute "DROP SEQUENCE IF EXISTS commerce_invoices_receipt_numbers_seq"
    execute "DROP SEQUENCE IF EXISTS commerce_orders_receipt_numbers_seq"
  end
end
