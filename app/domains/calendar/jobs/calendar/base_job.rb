module Calendar
  class BaseJob < ApplicationJob

    protected

    def broadcast_now_order_today(order_ids = [])
      Assistant::SendOrdersTodayJob.perform_now(order_ids)
    end
  end
end
