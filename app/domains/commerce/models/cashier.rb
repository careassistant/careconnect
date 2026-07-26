# frozen_string_literal: true

module Commerce
  # NOTE: Cashier represents a cash register session (open → closed). It tracks the opening/closing
  # cash balances and aggregates totals for all orders and invoices processed during the session.
  # Orders and invoices are nullified (not destroyed) when a cashier is deleted, preserving financial records.
  class Cashier < ApplicationRecord
    include ToStringAttributes
    include HashID

    hashid(
      salt: "Cashier",
      prefix: "T"
    )

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :name,
        :state,
        :opening_cash,
        :opened_at,
        :orders_total,
        :invoices_total
      ]

    enum :state,
      {
        open: "open",
        closed: "closed"
      },
      default: "open"

    belongs_to :branch, optional: true
    belongs_to :account

    has_many :orders, class_name: "Commerce::Order", dependent: :nullify, inverse_of: :cashier
    has_many :invoices, class_name: "Commerce::Invoice", dependent: :nullify, inverse_of: :cashier

    def self.current_for(account)
      open.find_by(account:)
    end

    validate :single_open_cashier_per_account, on: :create

    monetize :opening_cash_cents
    monetize :closing_cash_cents, allow_nil: true

    after_update :reconcile_daily_guarantees, if: [:saved_change_to_state?, :closed?]

    # NOTE: These are computed on-the-fly from associated records, not cached.
    # The migration has orders_total and invoices_total columns (monetized) which could be used
    # for snapshotting at close time, but these methods always reflect the live state.
    def orders_total
      orders.completed.sum(:total_cents).then { Money.new(_1, Organization.current.currency) }
    end

    def invoices_total
      invoices.paid.sum(:total_cents).then { Money.new(_1, Organization.current.currency) }
    end

    def name
      account.name
    end

    private

    def single_open_cashier_per_account
      return unless open?
      return unless self.class.open.where(account_id:).where.not(id:).exists?

      errors.add(:base, "This account already has an open cashier")
    end

    # Only enqueue when this is the last open cashier, so reconciliation runs once
    # after the true end-of-day (all registers closed).
    #
    # Auto-closed cashiers are skipped entirely: CashierAutoCloseJob force-closes at
    # org-local midnight, when Time.zone.today has already rolled over to the new day
    # (D+1) — reconciling "today" here would wrongly reconcile D+1's near-zero earnings
    # instead of the day that just ended. Commerce::DailyGuaranteeSweepJob already
    # reconciles Date.yesterday at org-local 01:00, correctly covering the closed day.
    def reconcile_daily_guarantees
      return if auto_closed?
      return if Commerce::Cashier.open.where.not(id:).exists?

      Commerce::GuaranteeReconciliationJob.perform_later(date: Time.zone.today)
    end
  end
end
