# frozen_string_literal: true

module API
  module Orders
    class LineItemsController < API::BaseController
      before_action :set_order
      before_action :set_line_item

      def update
        return render_error(:order_not_modifiable, :unprocessable_entity) unless @order.modifiable?
        return render_error(:invalid_quantity, :unprocessable_entity) if line_item_params[:unit_qty].to_i < 1

        @line_item.update!(unit_qty: line_item_params[:unit_qty])
        render json: @order.reload.to_string_hash_chat
      end

      def destroy
        return render_error(:order_not_modifiable, :unprocessable_entity) unless @order.modifiable?
        return render_error(:last_item, :unprocessable_entity) if @order.line_items.count == 1

        @line_item.destroy!
        @order.save!
        head :no_content
      end

      private

      def line_item_params
        params.permit(:unit_qty)
      end

      def set_order
        @order = Commerce::Order.find_by_hashid(params[:order_id])
      rescue ActiveRecord::RecordNotFound
        render_error(:order_not_found, :not_found)
      end

      def set_line_item
        return unless @order

        @line_item = @order.line_items.find_by_hashid(params[:id])
      rescue ActiveRecord::RecordNotFound
        render_error(:line_item_not_found, :not_found)
      end
    end
  end
end
