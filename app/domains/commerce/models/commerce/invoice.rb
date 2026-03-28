# frozen_string_literal: true

module Commerce
  class Invoice < ApplicationRecord
    include ReceiptNumberSequencing
    include StampStatusAt
    include TransitionStatusTo

    receipt_number_sequence prefix: "INV"
    transition_status_to(
      draft: %i[issued void],
      issued: %i[partially_paid paid void disputed],
      partially_paid: %i[paid void disputed],
      paid: %i[void], # edge case: refund scenario
      void: [],
      disputed: %i[paid void written_off],
      written_off: []
    )

    audited
    monetize :subtotal_cents
    monetize :total_cents

    # period_start     :date     — for outbound payout period
    # period_end       :date     — for outbound payout period
    # payment_method   :string   — cash / bank_transfer / gcash
    # reference_number :string
    # paid_at          :datetime
    # issued_at        :datetime

    enum :status,
      {
        draft: "draft",
        issued: "issued",
        partially_paid: "partially_paid",
        paid: "paid",
        void: "void",
        disputed: "disputed",
        written_off: "written_off"
      },
      default: "draft"

    enum :direction,
      {
        inbound: "inbound",   # customer → business
        outbound: "outbound"   # business → provider/customer
      }

    belongs_to :recipient, polymorphic: true # Customer / Provider
    belongs_to :cashier, class_name: "Commerce::Cashier", optional: true, inverse_of: :invoices
    belongs_to :billing_address, class_name: "Contact::Address", optional: true

    has_many :invoice_items, class_name: "Commerce::InvoiceItem"
    # inbound: commissions generated from this invoice
    has_many :commissions, class_name: "Commerce::Commission"
    # outbound: payout allocations on this invoice
    has_many :commission_payouts, class_name: "Commerce::CommissionPayout"
    has_many :paid_commissions, through: :commission_payouts, class_name: "Commerce::Commission", source: :commission
    has_many :payments, class_name: "Commerce::Payment"
    has_many :orders, class_name: "Commerce::Order"

    after_update :on_paid, if: [:saved_change_to_status?, :paid?]

    def customer_invoice?
      inbound? && recipient.is_a?(Customer::Record)
    end

    def payout_invoice?
      outbound? && recipient.is_a?(Provider::Profile)
    end

    private

    def on_paid
      if inbound?
        generate_commissions!   # customer paid → trigger debit commissions
      elsif payout_invoice?
        settle_commissions!     # outbound payout to provider → mark commissions as paid
      else
        generate_commissions!   # outbound refund to customer → trigger credit commissions
      end
    end

    def generate_commissions!
      Commerce::Commission.generate_from(self)
    end

    def settle_commissions!
      paid_commissions.each(&:recalculate_payment_status!)
    end
  end
end
