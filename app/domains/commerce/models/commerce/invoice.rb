# frozen_string_literal: true

module Commerce
  class Invoice < ApplicationRecord
    TRANSITIONS = {
      draft:          %i[issued void],
      issued:         %i[partially_paid paid void disputed],
      partially_paid: %i[paid void disputed],
      paid:           %i[void], # edge case: refund scenario
      void:           [],
      disputed:       %i[paid void written_off],
      written_off:    []
    }.freeze

    audited
    monetize :subtotal_cents
    monetize :total_cents

    # period_start     :date     — for outbound payout period
    # period_end       :date     — for outbound payout period
    # payment_method   :string   — cash / bank_transfer / gcash
    # reference_number :string
    # paid_at          :datetime
    # issued_at        :datetime

    enum :status, {
      draft:          "draft",
      issued:         "issued",
      partially_paid: "partially_paid",
      paid:           "paid",
      void:           "void",
      disputed:       "disputed",
      written_off:    "written_off"
    }

    enum :direction, {
      inbound:  "inbound",   # customer → business
      outbound: "outbound"   # business → provider
    }

    belongs_to :recipient, polymorphic: true # Customer / Provider
    belongs_to :cashier, polymorphic: true, optional: true       # cashier
    belongs_to :billing_address, class_name: "Contact::Address", optional: true

    has_many :invoice_items, class_name: "Commerce::InvoiceItem"
    has_many :commissions, class_name: "Commerce::Commission"
    has_many :payments

    validate :status_transition_allowed, if: :status_changed?

    after_update :on_paid, if: [:saved_chage_to_status?, :paid?]

    def transition_to!(new_status)
      update!(status: new_status)
    end

    def customer_invoice?
      inbound? && recipient.is_a?(Customer::Record)
    end

    def payout_invoice?
      outbound? && recipient.is_a?(Provider::Profile)
    end

    def total
      invoice_items.sum(&:signed_amount)
    end

    private

    def status_transition_allowed
      return if status_was.nil?

      allowed = TRANSITIONS.fetch(status_was.to_sym, [])
      return if allowed.include?(status.to_sym)

      errors.add(:status, :invalid_transition, from: status_was, to: status)
    end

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
