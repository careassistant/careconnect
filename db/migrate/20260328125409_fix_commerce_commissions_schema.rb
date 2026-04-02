# frozen_string_literal: true

class FixCommerceCommissionsSchema < ActiveRecord::Migration[8.0]
  def up
    # Drop old HABTM join table (invoice is now tracked via CommissionPayout)
    drop_table :commerce_commissions_commerce_invoices, if_exists: true

    # Add invoice reference (belongs_to instead of HABTM)
    unless column_exists?(:commerce_commissions, :invoice_id)
      add_reference :commerce_commissions,
        :invoice,
        null: false,
        foreign_key: {to_table: :commerce_invoices},
        index: {where: "invoice_id IS NOT NULL"}
    end

    # Add tip amount column
    unless column_exists?(:commerce_commissions, :tip_amount_cents)
      add_monetize :commerce_commissions, :tip_amount
    end

    # Remove legacy refunded_at (not part of new status model)
    remove_column :commerce_commissions, :refunded_at, if_exists: true

    # Create commission payouts join table
    unless table_exists?(:commerce_commission_payouts)
      create_table :commerce_commission_payouts do |t|
        t.belongs_to :commission, null: false, foreign_key: {to_table: :commerce_commissions}, index: true
        t.belongs_to :invoice, null: false, foreign_key: {to_table: :commerce_invoices}, index: true
        t.monetize :amount

        t.timestamps
      end
    end
  end

  def down
    drop_table :commerce_commission_payouts, if_exists: true
    remove_column :commerce_commissions, :invoice_id, if_exists: true
    remove_column :commerce_commissions, :tip_amount_cents, if_exists: true
    remove_column :commerce_commissions, :tip_amount_currency, if_exists: true
  end
end
