# frozen_string_literal: true

module Commerce
  class InvoiceItem < ApplicationRecord
    DEFAULT_DIRECTIONS = {
      core: :debit,
      charges: :debit,
      gratuity: :debit,
      commission: :debit,
      deduction: :credit
    }.freeze

    audited
    monetize :amount_cents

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
    belongs_to :reference, polymorphic: true, optional: true # Order / Commission

    validates :description, presence: true
    before_validation :set_default_direction, on: :create

    def signed_amount
      debit? ? amount : -amount
    end

    private

    def set_default_direction
      return if direction_changed?

      self.direction = DEFAULT_DIRECTIONS.fetch(kind.to_sym)
    end
  end
end
