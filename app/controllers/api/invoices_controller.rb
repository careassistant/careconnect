# frozen_string_literal: true

module API
  class InvoicesController < API::BaseController
    # NOTE: Custom error raised inside the transaction so Rails rolls back the invoice,
    # order status changes, and any partial DB writes before the controller renders 422.
    # StandardError (not ActiveRecord::Rollback) is used so it propagates out of the
    # transaction block and can be rescued here in the action.
    TenderedInsufficientError = Class.new(StandardError)

    def index
      since = case params[:period]
              when "two_weeks" then 14.days.ago
              when "month" then 30.days.ago
              when "quarter" then 90.days.ago
              else 7.days.ago
              end

      scope = query_inbound_paid_invoices.where(created_at: since..Time.current)

      if params[:before].present?
        cursor = begin
          Time.zone.parse(params[:before])
        rescue ArgumentError
          nil
        end
        scope = scope.where(created_at: ...cursor) if cursor
      end

      if params[:current_cashier].present?
        scope = scope.where(cashier: Current.cashier)
      end

      render json: scope.map { |i| i.to_string_hash_chat.merge("created_at" => i.created_at.iso8601) }
    end

    def show
      invoice = Commerce::Invoice.find_by_hashid(params[:id])
      render json: invoice.to_string_hash_chat
    rescue ActiveRecord::RecordNotFound
      render_error(:invoice_not_found, :not_found)
    end

    def summary
      render json: Commerce::Invoice.summary
    end

    def create
      order_ids = invoice_params[:order_ids]
      return render_error(:order_ids_blank, :unprocessable_entity) if order_ids.blank?
      return render_error(:recipient_name_required, :unprocessable_entity) if multi_order_missing_recipient?(order_ids)

      # NOTE: Array() normalises the result — find_by_hashid returns a single record for one
      # hashid but an Array for multiple. Wrapping ensures consistent enumerable behaviour downstream.
      orders = Array(Commerce::Order.find_by_hashid(order_ids))
      return render_not_ready_orders(orders) if not_ready_orders?(orders)

      invoice = build_invoice!(orders)
      render json: invoice.to_string_hash_chat, status: :created
    rescue TenderedInsufficientError
      render_error(:tendered_insufficient, :unprocessable_entity)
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
        # NOTE: Status is stamped after dispatch so the invoice already has a correct total_cents
        # before the tendered check runs. Completing the orders here (not via Order#on_completed)
        # is intentional — the checkout flow owns the transition; on_completed is for the
        # automated single-order path triggered by after_update.
        orders.each { |o| o.update!(status: :completed) }
        # NOTE: tendered is validated against invoice.total_cents (not order.total_cents) because
        # order.total_cents is 0 at this point — recalculate_totals runs before autosave computes
        # child amounts. The invoice total is authoritative.
        raise TenderedInsufficientError if tendered_insufficient_for?(invoice)

        complete_cash_payment!(invoice)
      end
      invoice
    end

    def find_or_create_recipient(orders)
      # NOTE: Single-order invoices derive the recipient from the order's own customer via
      # InvoiceIssuance's group_by(:customer) — no override needed. A force_recipient is only
      # required when multiple orders (potentially different customers) must be collapsed into
      # one invoice billed to a named party.
      return unless orders.size > 1

      Customer::Record.find_or_create_by!(name: invoice_params[:recipient_name])
    end

    def tendered_insufficient_for?(invoice)
      return false unless invoice_params.dig(:payment, :method) == "cash"

      invoice_params.dig(:payment, :tendered_cents).to_i < invoice.total_cents
    end

    def complete_cash_payment!(invoice)
      if invoice_params.dig(:payment, :method) == "cash"
        tendered_cents = invoice_params.dig(:payment, :tendered_cents).to_i
        invoice.payments.cash!(amount: invoice.total, tendered: Money.new(tendered_cents))
      end
    end

    def invoice_params
      params.permit(:recipient_name, order_ids: [], payment: [:method, :tendered_cents])
    end

    def query_inbound_paid_invoices
      per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, 50) : 10

      Commerce::Invoice.inbound.paid
        .order(created_at: :desc)
        .limit(per_page)
    end
  end
end
