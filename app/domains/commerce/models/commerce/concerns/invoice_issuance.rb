# frozen_string_literal: true

module Commerce
  module InvoiceIssuance
    extend ActiveSupport::Concern

    included do
      def issue_invoice
        self.class.issue_invoice([self])
      end
    end

    module ClassMethods
      def issue_invoice(collection = nil)
        Dispatch.new(
          invoice_items: collection.presence || all,
          recipient: @issue_invoice_to,
          commission_to: @approve_commission_to
        )
      end

      def issue_invoice_to(recipient, approve_commission_to: nil)
        @issue_invoice_to = recipient
        @approve_commission_to = approve_commission_to
      end
    end

    class Dispatch < ApplicationBase
      option :invoice_items
      option :recipient
      option :commission_to

      # NOTE: customer → business
      def dispatch_inbound
        to(:inbound)
      end

      # NOTE: business → provider
      def dispatch_outbound
        to(:outbound)
      end

      private
      def to(direction)
        @direction = direction
        invoice_items
          .group_by(&recipient)
          .each(&method(:create_invoice))
      end

      def create_invoice(recipient, invoice_items)

      end
    end
  end
end
