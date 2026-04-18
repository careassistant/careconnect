# frozen_string_literal: true

module Api
  class InvoicesController < Api::BaseController
    def show
      invoice = Commerce::Invoice.find_by_hashid(params[:id])
      render json: invoice
    rescue ActiveRecord::RecordNotFound
      render_error(:invoice_not_found, :not_found)
    end

    def create
      order_ids = invoice_params[:order_ids]
      return render_error(:order_ids_blank, :unprocessable_entity) if order_ids.blank?
      return render_error(:recipient_name_required, :unprocessable_entity) if multi_order_missing_recipient?(order_ids)

      orders = Array(Commerce::Order.find_by_hashid(order_ids))
      return render_not_ready_orders(orders) if not_ready_orders?(orders)

      invoice = build_invoice!(orders)
      render json: invoice, status: :created
    rescue ActiveRecord::RecordNotFound
      render_error(:orders_not_found, :not_found)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    private

    def multi_order_missing_recipient?(order_ids)
      order_ids.size > 1 && invoice_params[:recipient_name].blank?
    end

    def not_ready_orders?(orders)
      orders.reject(&:checking_out?).any?
    end

    def render_not_ready_orders(orders)
      not_ready = orders.reject(&:checking_out?)
      details   = {
        order_ids: not_ready.map(&:id),
        statuses: not_ready.each_with_object({}) { |o, h| h[o.id] = o.status }
      }
      render_error(:orders_not_ready, :unprocessable_entity, details: details)
    end

    def build_invoice!(orders)
      invoice = nil
      ApplicationRecord.transaction do
        recipient = find_or_create_recipient(orders)
        invoice   = Commerce::Order.where(id: orders.map(&:id)).issue_invoice(recipient:).dispatch_inbound
        orders.each { |o| o.update!(status: :completed) }
        create_payment!(invoice)
      end
      invoice
    end

    def find_or_create_recipient(orders)
      return unless orders.size > 1

      Customer::Record.find_or_create_by!(name: invoice_params[:recipient_name])
    end

    def create_payment!(invoice)
      tendered = invoice_params.dig(:payment, :tendered_cents).to_i
      invoice.payments.create!(
        method: invoice_params.dig(:payment, :method),
        amount: invoice.total,
        tendered_cents: tendered,
        change_cents: tendered - invoice.total_cents
      )
    end

    def invoice_params
      params.permit(:recipient_name, order_ids: [], payment: [:method, :tendered_cents])
    end
  end
end
