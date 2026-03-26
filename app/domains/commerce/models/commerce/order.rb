# frozen_string_literal: true

module Commerce
  class Order < ApplicationRecord
    TRANSITIONS = {
      draft:       %i[pending cancelled],
      pending:     %i[confirmed cancelled],
      confirmed:   %i[in_progress cancelled],
      in_progress: %i[completed cancelled],
      completed:   %i[refunded],
      cancelled:   [],
      refunded:    []
    }.freeze

    include InvoiceIssuance
    issue_invoice_to(:customer, approve_commission_to: :attendant)

    audited
    monetize :subtotal_cents
    monetize :total_cents

    enum :status, {
      draft:       "draft",
      pending:     "pending",
      confirmed:   "confirmed",
      in_progress: "in_progress",
      completed:   "completed",
      cancelled:   "cancelled",
      refunded:    "refunded"
    }

    belongs_to :customer, polymorphic: true
    belongs_to :created_by, polymorphic: true, optional: true    # calendar/event, recurring model
    belongs_to :cashier, polymorphic: true, optional: true       # cashier
    belongs_to :attendant, polymorphic: true, optional: true     # provider/profile
    belongs_to :station, optional: true                          # table/seat/garage port/room/cinema
    belongs_to :delivery_address, class_name: "Contact::Address", optional: true

    has_many :line_items, class_name: "Commerce::OrderItem" do
      def subtotal
        select(&:core_kind?).sum(&:signed_amount)
      end

      def adjustments_total
        select(&:adjustment_kind?).sum(&:signed_amount)
      end

      def total
        subtotal + adjustments_total
      end

      def total_discounts
        select(&:discount_kind?).sum(&:signed_amount)
      end

      def total_taxes
        select(&:tax?).sum(&:signed_amount)
      end

      def total_tips
        select(&:tip?).sum(&:signed_amount)
      end
    end

    validate :status_transition_allowed, if: :status_changed?

    before_save :compute_percentage_adjustments
    before_save :recalculate_totals

    after_update :on_completed, if: [:saved_change_to_status?, :completed?]

    class << self
      def total
        Money.from_cents(pick(arel_table[:total_cents].sum))
      end
    end

    def transition_to!(new_status)
      update!(status: new_status)
    end

    private

    def on_completed
      generate_invoice
    end

    def status_transition_allowed
      return if status_was.nil?

      allowed = TRANSITIONS.fetch(status_was.to_sym, [])
      return if allowed.include?(status.to_sym)

      errors.add(:status, :invalid_transition, from: status_was, to: status)
    end

    def compute_percentage_adjustments
      line_items.select(&:percentage_adjustment_kind?).each do |li|
        li.base_amount = resolve_base_amount(li)
      end
    end

    def recalculate_totals
      self.subtotal = line_items.subtotal
      self.total = line_items.total
    end

    def resolve_base_amount(line_item)
      case line_item.kind
      when "tax", "discount", "surcharge"
        line_items.subtotal
      when "tip"
        line_items.subtotal
      else
        line_items.subtotal
      end
    end
  end
end
