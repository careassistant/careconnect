# frozen_string_literal: true

module Commerce
  class Cashier < ApplicationRecord
    enum state: {
      open:     "open",
      closed:   "closed",
    }, default: "open"

    belongs_to :branch, optional: true
    belongs_to :account

    has_many :orders, dependent: :nullify
    has_many :invoices, dependent: :nullify

    monetize :opening_cash_cents
    monetize :closing_cash_cents

    def orders_total
      orders.completed.total
    end

    def invoices_total
      orders.completed.total
    end
  end
end
