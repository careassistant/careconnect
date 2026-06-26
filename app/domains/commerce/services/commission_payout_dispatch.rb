# frozen_string_literal: true

module Commerce
  # Pays a provider a custom amount, allocated oldest-first across their unpaid
  # debit commissions. Builds one outbound payout invoice, creates a CommissionPayout
  # per allocation (the model's amount_does_not_exceed_remaining validation guards each),
  # and records a full cash payment which flips the invoice to :paid → Invoice#on_paid
  # → settle_commissions!. Tips are included via Commission#remaining_amount.
  class CommissionPayoutDispatch < ApplicationBase
    AmountInvalid            = Class.new(StandardError)
    AmountExceedsOutstanding = Class.new(StandardError)
    PaymentMethodUnsupported = Class.new(StandardError)

    option :provider
    option :amount # Money
    option :payment_method, default: -> { :cash }

    def call
      validate!
      ApplicationRecord.transaction do
        invoice = build_invoice
        allocate.each do |commission, portion|
          Commerce::CommissionPayout.create!(commission: commission, invoice: invoice, amount: portion)
        end
        invoice.payments.in_full_cash!
        invoice
      end
    end

    private

    def validate!
      raise PaymentMethodUnsupported unless payment_method.to_sym == :cash
      raise AmountInvalid unless amount.positive?
      raise AmountExceedsOutstanding if amount > outstanding
    end

    def build_invoice
      invoice = Commerce::Invoice.create!(direction: :outbound, recipient: provider)
      invoice.invoice_items.create!(kind: :commission, amount: amount, description: "Commission payout")
      invoice.update!(subtotal: amount, total: amount)
      invoice.issued!
      invoice
    end

    # Greedily assigns min(remaining, amount_left) oldest-first until the amount is spent.
    def allocate
      left = amount
      unpaid_commissions.each_with_object([]) do |commission, acc|
        break acc unless left.positive?

        portion = [commission.remaining_amount, left].min
        acc << [commission, portion]
        left -= portion # rubocop:disable Layout/ExtraSpacing
      end
    end

    def outstanding
      unpaid_commissions.sum(Money.new(0, currency), &:remaining_amount)
    end

    def unpaid_commissions
      @unpaid_commissions ||= Commerce::Commission.debit
        .where(recipient: provider)
        .where.not(status: :cancelled)
        .order(created_at: :asc)
        .select { |commission| commission.remaining_amount.positive? }
    end

    def currency
      amount.currency
    end
  end
end
