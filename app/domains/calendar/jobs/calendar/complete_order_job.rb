module Calendar
  class CompleteOrderJob < BaseJob

    attr_reader :booking, :order

    def perform(event_booking_id:)
      @booking = Event.find(event_booking_id)
      @order = Commerce::Order.find_by!(created_by: booking)
      audited_current_account { completed_order }
    end

    def create_order_from_booking
      order.transition_to!(:completed)
      broadcast_now_order_today([order.id])
    end
  end
end
