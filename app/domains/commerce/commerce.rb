# frozen_string_literal: true

module Commerce
  module_function

  def self.table_name_prefix
    "commerce_"
  end

  def query_orders_today(filter_orders_ids = [])
    query = Order.today.or(Order.active)
    Array(filter_orders_ids).any? ? query.where(id: filter_orders_ids) : query
  end

  def query_invoices_today(filter_invoice_ids = [])
    query = Invoice.today
    Array(filter_invoice_ids).any? ? query.where(id: filter_invoice_ids) : query
  end
end
