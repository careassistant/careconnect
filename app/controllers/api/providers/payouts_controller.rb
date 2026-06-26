# frozen_string_literal: true

module API
  module Providers
    class PayoutsController < API::BaseController
      before_action :set_provider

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
        @provider = Provider::Profile.find(params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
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
          commission_id: commission.id,
          date: commission.created_at.to_date.iso8601,
          earned: money(commission.total_payout_amount),
          allocated: money(commission_payout.amount),
          coverage: full ? "full" : "partial"
        }
      end

      def money(value)
        value.to_hash.transform_keys(&:to_s)
      end
    end
  end
end
