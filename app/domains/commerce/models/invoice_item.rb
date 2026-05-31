# frozen_string_literal: true

module Commerce
  class InvoiceItem < ApplicationRecord
    include ToStringAttributes
    include HashID

    # NOTE: Invoice items use coarser kinds than order items (see OrderItem::INVOICE_KIND_MAP).
    # Multiple order item kinds collapse into one invoice item kind during invoice generation.
    DEFAULT_DIRECTIONS = {
      core: :debit,
      charges: :debit,
      gratuity: :debit,
      commission: :debit,
      deduction: :credit
    }.freeze

    hashid(
      salt: 'InvoiceItem',
      length: 5,
      code_charset: "abdefghjklmnqrstuvwxyz123456789",
      prefix: ->(item = nil) { [item&.invoice&.hashid, ':'].compact.join }
    )

    audited
    monetize :amount_cents

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :kind,
        :description,
        :reference,
        :direction,
        :amount
      ]

    # Snapshotted from LineItem at invoice generation time
    # kind        :string
    # label       :string
    # unit_price  :decimal
    # quantity    :integer
    # direction   :string

    enum :kind,
      {
        core: "core",      # services / products
        charges: "charges",   # tax, surcharge, fee, penalty
        gratuity: "gratuity",  # tip
        deduction: "deduction", # discount, voucher
        commission: "commission"
      },
      default: "core"

    enum :direction,
      {
        debit: "debit",
        credit: "credit"
      }

    belongs_to :invoice, class_name: "Commerce::Invoice"
    # NOTE: Polymorphic reference back to source — Order for standard invoice items,
    # Commission for payout invoice items. nil when invoice covers multiple orders.
    belongs_to :reference, polymorphic: true, optional: true # Order / Commission

    validates :description, presence: true
    before_validation :set_default_direction, on: :create

    def signed_amount
      debit? ? amount : -amount
    end

    private

    # NOTE: Same direction_changed? guard pattern as OrderItem — prevents overwriting
    # an explicitly-provided direction with the default.
    def set_default_direction
      return if direction_changed?

      self.direction = DEFAULT_DIRECTIONS.fetch(kind.to_sym)
    end
  end
end
