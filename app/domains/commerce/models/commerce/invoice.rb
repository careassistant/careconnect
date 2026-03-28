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
        outbound: "outbound"   # business → provider
      }

    belongs_to :recipient, polymorphic: true # Customer / Provider
    belongs_to :cashier, class_name: "Commerce::Cashier", optional: true
    belongs_to :billing_address, class_name: "Contact::Address", optional: true

    has_many :invoice_items, class_name: "Commerce::InvoiceItem"
    has_many :commissions, class_name: "Commerce::Commission"
    has_many :payments

    after_update :on_paid, if: [:saved_change_to_status?, :paid?]

    def transition_to!(new_status)
      update!(status: new_status)
    end

    def customer_invoice?
      inbound? && recipient.is_a?(Customer::Record)
    end

    def payout_invoice?
      outbound? && recipient.is_a?(Provider::Profile)
    end

    private

    def on_paid
      # return unless saved_change_to_status? && paid?

      if inbound?
        generate_commissions!   # customer paid → trigger commissions
      elsif outbound?
        settle_commissions!     # provider paid → mark commissions as paid
      end
    end

    def generate_commissions!
      invoice_items.each do |item|
        Commerce::Commission.generate_from(item)
      end
    end

    def settle_commissions!
      invoice_items
        .flat_map(&:commissions)
        .each { |c| c.update!(status: :paid, paid_at: Time.current) }
    end
  end
end
