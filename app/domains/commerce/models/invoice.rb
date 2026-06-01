# frozen_string_literal: true

module Commerce
  class Invoice < ApplicationRecord
    include ReceiptNumberSequencing
    include StampStatusAt
    include TransitionStatusTo
    include ToStringAttributes
    include HashID
    include InvoiceSummarizable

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
    hashid(
      salt: "Invoice",
      prefix: "I"
    )

    audited
    monetize :subtotal_cents
    monetize :total_cents

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :receipt_number,
        :status,
        :total,
        :recipient,
        :invoice_items,
        :payments,
        :cashier
      ]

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

    # NOTE: direction determines the flow of money and drives post-payment behavior (on_paid).
    # inbound  = customer paying the business (generates debit commissions for the attendant).
    # outbound = business paying out to provider OR refunding a customer.
    enum :direction,
      {
        inbound: "inbound",   # customer → business
        outbound: "outbound"   # business → provider/customer
      }

    belongs_to :recipient, polymorphic: true # Customer / Provider
    belongs_to :cashier, class_name: "Commerce::Cashier", optional: true, inverse_of: :invoices
    before_create { self.cashier ||= Current.cashier }
    belongs_to :billing_address, class_name: "Contact::Address", optional: true

    has_many :invoice_items, class_name: "Commerce::InvoiceItem"
    # NOTE: inbound invoices generate commissions (one commission per order with an attendant)
    has_many :commissions, class_name: "Commerce::Commission"
    # NOTE: outbound payout invoices reference commission_payouts that allocate payment to commissions
    has_many :commission_payouts, class_name: "Commerce::CommissionPayout"
    has_many :paid_commissions, through: :commission_payouts, class_name: "Commerce::Commission", source: :commission

    has_many :payments, class_name: "Commerce::Payment" do
      def in_full_cash!
        invoice = proxy_association.owner
        cash!(amount: invoice.total, tendered: invoice.total)
      end

      def cash!(tendered:, amount:)
        completed.create!(
          method: :cash,
          amount: amount,
          tendered: tendered,
          change: tendered - amount
        )
      end
    end

    has_many :orders, class_name: "Commerce::Order"
    has_many :order_items, through: :orders, class_name: "Commerce::OrderItem", source: :line_items

    # NOTE: Central trigger in the Order → Invoice → Commission chain.
    # When Payment#sync_invoice_payment_status! transitions the invoice to :paid, this fires.
    after_update :on_paid, if: [:saved_change_to_status?, :paid?]

    scope :today, -> { where(created_at: Time.zone.today.all_day) }

    def customer_invoice?
      inbound? && recipient.is_a?(Customer::Record)
    end

    def payout_invoice?
      outbound? && recipient.is_a?(Provider::Profile)
    end

    private

    # NOTE: Three distinct paths based on direction + recipient type:
    # 1. inbound (customer paid)           → generate debit commissions for attendants
    # 2. outbound + provider (payout)      → settle/recalculate commission payment statuses
    # 3. outbound + customer (refund)      → generate credit commissions to reverse earnings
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
