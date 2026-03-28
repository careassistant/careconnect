# frozen_string_literal: true

class AddStatusTimestampsToCommerceInvoices < ActiveRecord::Migration[8.0]
  def change
    change_table :commerce_invoices do |t|
      t.datetime :issued_at
      t.datetime :partially_paid_at
      t.datetime :paid_at
      t.datetime :void_at
      t.datetime :disputed_at
      t.datetime :written_off_at
    end
  end
end
