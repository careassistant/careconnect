# frozen_string_literal: true

module API
  module Providers
    # Manual commission entry — lets an admin record commission earned outside this
    # system so carried-forward balances can be paid out through the normal flow.
    # `destroy` cancels the entry; it never deletes the row.
    class CommissionsController < API::BaseController
      before_action :set_provider

      def create
        authorize! Commerce::Commission, to: :create?

        commission = Commerce::ManualCommissionEntry.new(
          provider: @provider,
          amount: Money.new(commission_params[:amount_cents].to_i, currency),
          earned_on: parsed_earned_on,
          note: commission_params[:note].presence
        ).call

        render json: commission_payload(commission), status: :created
      rescue Commerce::ManualCommissionEntry::AmountInvalid
        render_error(:amount_invalid, :unprocessable_entity)
      rescue Commerce::ManualCommissionEntry::EarnedOnInvalid
        render_error(:earned_on_invalid, :unprocessable_entity)
      rescue Commerce::ManualCommissionEntry::TenantMissing
        render_error(:tenant_missing, :unprocessable_entity)
      end

      def destroy
        authorize! Commerce::Commission, to: :destroy?

        commission = Commerce::Commission.find_by(id: params[:id], recipient: @provider)
        return render_error(:commission_not_found, :not_found) if commission.blank?

        Commerce::ManualCommissionCancellation.new(commission: commission).call
        head :no_content
      rescue Commerce::ManualCommissionCancellation::NotManual
        render_error(:commission_not_manual, :unprocessable_entity)
      rescue Commerce::ManualCommissionCancellation::AlreadyPaid
        render_error(:commission_already_paid, :unprocessable_entity)
      end

      private

      def set_provider
        @provider = Provider::Profile.find_by!(code: params[:provider_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:provider_not_found, :not_found)
      end

      def commission_params
        params.permit(:amount_cents, :earned_on, :note)
      end

      # NOTE: Returns nil for blank/unparseable input so the service raises
      # EarnedOnInvalid, keeping validation in one place.
      def parsed_earned_on
        Date.parse(commission_params[:earned_on].to_s)
      rescue ArgumentError, TypeError
        nil
      end

      def currency
        Organization.current&.currency || "PHP"
      end

      def commission_payload(commission)
        {
          id: commission.id,
          date: (commission.earned_on || commission.created_at.to_date).iso8601,
          amount: commission.total_payout_amount.to_hash.transform_keys(&:to_s),
          note: commission.note,
          manual: commission.manual,
          status: commission.status
        }
      end
    end
  end
end
