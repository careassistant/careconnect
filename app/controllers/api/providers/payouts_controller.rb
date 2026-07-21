# frozen_string_literal: true

module API
  module Providers
    class PayoutsController < API::BaseController
      before_action :set_provider

      def index
        render json: {
          summary: summary,
          unpaid_commissions: unpaid_commissions.map { |c| unpaid_row(c) },
          payouts: payout_invoices.map { |invoice| payout_row(invoice) }
        }
      end

      def show
        invoice = Commerce::Invoice.find_by_hashid(params[:id], skip_invalid: true)
        return render_error(:payout_not_found, :not_found) unless payout_for_provider?(invoice)

        render json: payout_detail(invoice)
      rescue ActiveRecord::RecordNotFound
        render_error(:payout_not_found, :not_found)
      end

      def create
        invoice = Commerce::CommissionPayoutDispatch.new(
          provider: @provider,
          amount: Money.new(payout_params[:amount_cents].to_i, "PHP"),
          payment_method: payout_params.dig(:payment, :method).to_s
        ).call

        render json: payout_detail(invoice), status: :created
      rescue Commerce::CommissionPayoutDispatch::AmountInvalid
        render_error(:amount_invalid, :unprocessable_entity)
      rescue Commerce::CommissionPayoutDispatch::AmountExceedsOutstanding
        render_error(:amount_exceeds_outstanding, :unprocessable_entity)
      rescue Commerce::CommissionPayoutDispatch::PaymentMethodUnsupported
        render_error(:payment_method_unsupported, :unprocessable_entity)
      end

      private

      def set_provider
        @provider = Provider::Profile.find_by!(code: params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      def payout_for_provider?(invoice)
        invoice.present? && invoice.outbound? && invoice.recipient == @provider
      end

      def payout_params
        params.permit(:amount_cents, payment: [:method])
      end

      def payout_detail(invoice)
        payment = invoice.payments.completed.first
        {
          receipt: invoice.receipt_number,
          hashid: invoice.hashid,
          date: invoice.created_at.iso8601,
          amount: money(invoice.total),
          method: payment&.method,
          status: invoice.status,
          provider: {code: @provider.code, name: @provider.name},
          settled: invoice.commission_payouts.map { |cp| settled_row(cp) }
        }
      end

      def settled_row(commission_payout)
        commission = commission_payout.commission
        full       = commission_payout.amount == commission.total_payout_amount
        {
          commission_code: commission.id.to_s,
          date: commission.created_at.to_date.iso8601,
          earned: money(commission.total_payout_amount),
          allocated: money(commission_payout.amount),
          coverage: full ? "full" : "partial"
        }
      end

      def money(value)
        value.to_hash.transform_keys(&:to_s)
      end

      def summary
        earned   = unpaid_commissions_all.sum(zero, &:total_payout_amount)
        paid_out = payout_invoices_all.sum(zero, &:total)
        unpaid   = unpaid_commissions
        oldest   = unpaid.first&.created_at&.to_date
        {
          total_earned: money(earned),
          paid_out: money(paid_out),
          outstanding: money(earned - paid_out),
          commissions_count: unpaid_commissions_all.size,
          payouts_count: payout_invoices_all.size,
          unpaid_count: unpaid.size,
          oldest_unpaid_date: oldest&.iso8601
        }
      end

      def unpaid_row(commission)
        {
          code: commission.id.to_s,
          date: (commission.earned_on || commission.created_at.to_date).iso8601,
          remaining: money(commission.remaining_amount),
          manual: commission.manual,
          note: commission.note
        }
      end

      def payout_row(invoice)
        {
          receipt: invoice.receipt_number,
          hashid: invoice.hashid,
          date: invoice.created_at.iso8601,
          amount: money(invoice.total),
          settled_count: invoice.commission_payouts.size,
          status: invoice.status
        }
      end

      def unpaid_commissions_all
        @unpaid_commissions_all ||= Commerce::Commission.debit
          .where(recipient: @provider).where.not(status: :cancelled)
          .order(created_at: :asc).to_a
      end

      def unpaid_commissions
        @unpaid_commissions ||= unpaid_commissions_all.select { |c| c.remaining_amount.positive? }
      end

      def payout_invoices_all
        @payout_invoices_all ||= Commerce::Invoice.outbound
          .where(recipient: @provider).order(created_at: :desc).to_a
      end

      def payout_invoices
        scope    = Commerce::Invoice.outbound.where(recipient: @provider).order(created_at: :desc)
        per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, 50) : 10
        scope    = scope.where(created_at: ...cursor) if cursor
        scope.limit(per_page).to_a
      end

      def cursor
        return if params[:before].blank?

        Time.zone.parse(params[:before])
      rescue ArgumentError
        nil
      end

      def zero
        Money.new(0, "PHP")
      end
    end
  end
end
