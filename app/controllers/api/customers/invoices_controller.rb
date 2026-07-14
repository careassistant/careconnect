# frozen_string_literal: true

module API
  module Customers
    class InvoicesController < API::BaseController
      before_action :set_customer

      def index
        scope = Commerce::Invoice.where(recipient: @customer, direction: :inbound).order(created_at: :desc)

        if params[:before].present?
          cursor = begin
            Time.zone.parse(params[:before])
          rescue ArgumentError
            nil
          end
          scope  = scope.where(created_at: ...cursor) if cursor
        end

        per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, 50) : 10
        render json: scope.limit(per_page).map { |i| i.to_string_hash_chat.merge("created_at" => i.created_at.iso8601) }
      end

      private

      def set_customer
        @customer = Customer::Record.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:customer_not_found, :not_found)
      end
    end
  end
end
