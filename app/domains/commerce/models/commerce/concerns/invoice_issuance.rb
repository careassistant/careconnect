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
      def issue_invoice(collection = nil)
        Dispatch.new(
          orders: collection.presence || all,
          recipient: @issue_invoice_to,
          commission_to: @approve_commission_to,
          line_items_via: @invoice_line_items_via
        )
      end

      def issue_invoice_to(recipient, approve_commission_to: nil, line_items: ->(o) { o.line_items.to_a })
        @issue_invoice_to       = recipient
        @approve_commission_to  = approve_commission_to
        @invoice_line_items_via = line_items
      end
    end

    class Dispatch < ApplicationBase
      option :orders
      option :recipient
      option :commission_to
      option :line_items_via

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
        @direction = direction
        ApplicationRecord.transaction do
          invoices = orders
            .group_by(&recipient)
            .map { |rcpt, grp| create_invoice(rcpt, grp) }
          invoices.one? ? invoices.first : invoices
        end
      end

      def create_invoice(rcpt, orders)
        all_line_items = orders.flat_map { |o| line_items_via.call(o) }

        rcpt.with_record_lock do
          invoice = Commerce::Invoice.create!(
            direction: @direction,
            recipient: rcpt
          )

          build_invoice_items(invoice, all_line_items, orders)
          finalize_invoice(invoice, orders)
        end
      end

      def build_invoice_items(invoice, line_items, orders)
        reference = orders.one? ? orders.first : nil

        line_items.group_by(&:invoice_kind).each do |invoice_kind, items|
          total_amount = items.sum(&:signed_amount)

          description = [
            invoice_kind.to_s.titleize,
            items.filter_map(&:description).uniq
          ]

          invoice.invoice_items.create!(
            kind: invoice_kind,
            direction: total_amount.negative? ? :credit : :debit,
            amount: total_amount.abs,
            description: description.join(" - "),
            reference: reference
          )
        end
      end

      def finalize_invoice(invoice, orders)
        invoice.update!(
          subtotal: invoice.invoice_items.select(&:core?).sum(&:signed_amount),
          total: invoice.invoice_items.sum(&:signed_amount)
        )

        orders.each { |o| o.update_columns(invoiced_at: Time.current, invoice_id: invoice.id) }

        invoice
      end
    end
  end
end
