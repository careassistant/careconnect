# frozen_string_literal: true

module API
  class OrdersController < API::BaseController
    def index
      render json: checking_out_orders.map(&:to_string_hash_chat)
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

    def checking_out_orders
      query_orders = Commerce::Order.checking_out.today
      if params[:ids].present?
        hashids = params[:ids].split(",")
        begin
          Array(query_orders.find_by_hashid(hashids, skip_invalid: true))
        rescue ActiveRecord::RecordNotFound
          Commerce::Order.none
        end
      else
        query_orders
      end
    end

    def cancel_params
      params.permit(:cancellation_reason)
    end
  end
end
