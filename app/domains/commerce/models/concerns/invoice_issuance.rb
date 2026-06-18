# frozen_string_literal: true

module Commerce
  module InvoiceIssuance
    extend ActiveSupport::Concern

    included do
      def issue_invoice
        self.class.issue_invoice([self])
      end
    end

    class_methods do
      # NOTE: Returns a Dispatch service object (not yet executed). Call dispatch_inbound/dispatch_outbound to run.
      # When recipient: is given it overrides normal grouping (force_recipient). When collection is nil the
      # guard inside Dispatch enforces that multi-order calls must supply a recipient.
      def issue_invoice(collection = nil, recipient: nil)
        Dispatch.new(
          orders: collection.presence || all,
          recipient: @issue_invoice_to,
          commission_to: @approve_commission_to,
          line_items_via: @invoice_line_items_via,
          force_recipient: recipient
        )
      end

      # NOTE: Class-level DSL that configures how this model issues invoices.
      # `recipient` is a method name (symbol) called on each order to determine invoice grouping.
      # `line_items` lambda controls which items are extracted — Commission overrides
      # this to pass itself as the line item.
      def issue_invoice_to(recipient, approve_commission_to: nil, line_items: ->(o) { o.line_items.to_a })
        @issue_invoice_to       = recipient
        @approve_commission_to  = approve_commission_to
        @invoice_line_items_via = line_items
      end
    end

    # NOTE: Dispatch is a service object (Dry::Initializer via ApplicationBase) that groups orders by
    # recipient and creates one Invoice per recipient inside a transaction. This enables batch invoicing
    # (multiple orders → one invoice) and is reused by both Order (line_items) and Commission (self-as-item).
    class Dispatch < ApplicationBase
      option :orders
      option :recipient
      option :commission_to
      option :line_items_via
      option :force_recipient, default: proc {}

      # NOTE: customer/profile → business
      def dispatch_inbound
        to(:inbound)
      end

      # NOTE: business → customer/profile (refund)
      def dispatch_outbound
        to(:outbound)
      end

      private

      def to(direction)
        orders_array = orders.to_a
        if orders_array.size > 1 && force_recipient.nil?
          raise ArgumentError, "recipient required for multi-order invoices"
        end

        @direction = direction
        ApplicationRecord.transaction do
          # NOTE: group_by(&recipient) calls the method named by the symbol (e.g. :customer) on each order,
          # so all orders for the same customer/provider are merged into a single invoice.
          # When force_recipient is set, all orders are billed to that single recipient instead.
          groups   = force_recipient ? {force_recipient => orders_array} : orders_array.group_by(&recipient)
          invoices = groups.map { |rcpt, grp| create_invoice(rcpt, grp) }
          # NOTE: Unwrap single-element array for ergonomic return (one order → one invoice, not an array).
          invoices.one? ? invoices.first : invoices
        end
      end

      def create_invoice(rcpt, orders)
        all_line_items = orders.flat_map { |o| line_items_via.call(o) }

        # NOTE: with_record_lock prevents duplicate invoice creation for the same recipient
        # in concurrent requests (e.g. two orders completing simultaneously).
        rcpt.with_record_lock do
          invoice = Commerce::Invoice.create!(
            direction: @direction,
            recipient: rcpt,
            cashier: Current.cashier
          )

          build_invoice_items(invoice, all_line_items, orders)
          issue_invoice(invoice, orders)
        end
      end

      def build_invoice_items(invoice, line_items, orders)
        # NOTE: Only set reference when there's a single order; multi-order invoices have no single reference.
        reference = orders.one? ? orders.first : nil

        # NOTE: Line items are grouped by invoice_kind (core/charges/gratuity/deduction/commission)
        # and collapsed into one InvoiceItem per kind. This is a summarization — individual order items
        # are not preserved on the invoice; only their aggregate per kind.
        line_items.group_by(&:invoice_kind).each do |invoice_kind, items|
          total_amount = items.sum(&:signed_amount)

          description = [
            invoice_kind.to_s.titleize,
            items.filter_map(&:description).uniq
          ]

          # NOTE: Direction is derived from the sign of the aggregated amount, not from the source items.
          # A group of mixed credits/debits nets to whichever side is larger.
          invoice.invoice_items.create!(
            kind: invoice_kind,
            direction: total_amount.negative? ? :credit : :debit,
            amount: total_amount.abs,
            description: description.join(" - "),
            reference: reference
          )
        end
      end

      def issue_invoice(invoice, orders)
        # NOTE: subtotal = only core items (services/products); total = all items including adjustments.
        invoice.update!(
          subtotal: invoice.invoice_items.select(&:core?).sum(&:signed_amount),
          total: invoice.invoice_items.sum(&:signed_amount)
        )

        # NOTE: update_columns bypasses callbacks/validations intentionally — we only need to stamp
        # invoiced_at and link invoice_id without re-triggering order callbacks or re-validating.
        orders.each do |o|
          cols              = {invoiced_at: Time.current}
          cols[:invoice_id] = invoice.id if o.respond_to?(:invoice_id) && o.invoice_id.blank?
          o.update_columns(**cols)
        end

        invoice.tap(&:issued!)
      end
    end
  end
end
