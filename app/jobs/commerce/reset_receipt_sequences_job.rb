# frozen_string_literal: true

module Commerce
  class ResetReceiptSequencesJob < ApplicationJob
    queue_as :cron

    def perform
      Organization.find_each do |org|
        org.switch do
          conn = ActiveRecord::Base.connection
          conn.execute("ALTER SEQUENCE commerce_orders_receipt_numbers_seq RESTART WITH 1")
          conn.execute("ALTER SEQUENCE commerce_invoices_receipt_numbers_seq RESTART WITH 1")
        end
      rescue => e
        Rails.error.report(e, context: {organization: org.tenant_name})
      end
    end
  end
end
