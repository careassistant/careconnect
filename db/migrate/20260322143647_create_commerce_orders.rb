# frozen_string_literal: true

class CreateCommerceOrders < ActiveRecord::Migration[8.0]
  def change
    create_table :commerce_orders do |t|
      t.monetize :subtotal
      t.monetize :total
      t.string :status, index: true

      t.belongs_to :customer, polymorphic: true, index: { where: "customer_id IS NOT NULL" } # customer
      t.belongs_to :created_by, polymorphic: true # calendar/event recurring order
      t.belongs_to :cashier, polymorphic: true, index: { where: "cashier_id IS NOT NULL" } # branch owner of the invoice
      t.belongs_to :attendant, polymorphic: true, index: { where: "attendant_id IS NOT NULL" } # provider/profile
      t.belongs_to :station, polymorphic: true, index: { where: "station_id IS NOT NULL" } # table/seat/garage port/room
      t.belongs_to :delivery_address, index: { where: "delivery_address_id IS NOT NULL" }

      t.datetime :in_progress_at
      t.datetime :completed_at
      t.datetime :cancelled_at
      t.datetime :refunded_at
      t.datetime :invoiced_at

      t.timestamps
    end
  end
end
