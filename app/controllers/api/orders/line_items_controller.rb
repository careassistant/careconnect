# frozen_string_literal: true

module API
  module Orders
    class LineItemsController < API::BaseController
      before_action :set_order
      before_action :set_line_item

      def destroy
        return render_error(:order_not_modifiable, :unprocessable_entity) unless @order.modifiable?
        return render_error(:last_item, :unprocessable_entity) if @order.line_items.count == 1

        @line_item.destroy!
        @order.save!
        head :no_content
      end

      private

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
