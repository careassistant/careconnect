# frozen_string_literal: true

module Commerce
  class Cashier < ApplicationRecord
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

    monetize :opening_cash_cents
    monetize :closing_cash_cents

    def orders_total
      orders.completed.total
    end

    def invoices_total
      invoices.paid.sum(:total_cents).then { Money.new(_1, "PHP") }
    end
  end
end
