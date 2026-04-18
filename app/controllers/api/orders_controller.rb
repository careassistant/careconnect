# frozen_string_literal: true

module Api
  class OrdersController < Api::BaseController
    def index
      orders = Commerce::Order.checking_out
      render json: orders.map(&:to_string_hash_chat)
    end

    def destroy
      order = Commerce::Order.find_by_hashid(params[:id])
      order.update!(status: :cancelled, cancellation_reason: cancel_params[:cancellation_reason])
      head :no_content
    rescue ActiveRecord::RecordNotFound
      render_error(:order_not_found, :not_found)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    private

    def cancel_params
      params.permit(:cancellation_reason)
    end
  end
end
