# frozen_string_literal: true

module Calendar
  class CheckoutOrderJob < BaseJob
    attr_reader :booking, :order

    def perform(event_booking_id:)
      @booking = Event.find(event_booking_id)
      @order = Commerce::Order.find_by!(created_by: booking)
      audited_current_account { move_to_checkout }
    end

    private

    def move_to_checkout
      order.transition_to!(:checking_out)
      broadcast_now_order_today([order.id])
    end
  end
end
