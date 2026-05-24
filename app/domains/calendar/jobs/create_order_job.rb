module Calendar
  class CreateOrderJob < BaseJob

    attr_reader :booking, :catalog_service

    def perform(event_booking_id:)
      @booking = Event.find event_booking_id
      @catalog_service = Catalog::Service.hybrid_search(@booking.title).first
      audited_current_account { create_order_from_booking }
    end

    def create_order_from_booking
      order = Commerce::Order.create!(
        created_by: booking,
        customer: booking.customer,
        attendant: booking.owner,
        status: :draft
      )

      # 2. Add line items (autosave: true persists them with order.save!)
      order.line_items.build(
        kind: :service,
        description: catalog_service.name,
        unit_price: catalog_service.price,
        unit_qty: 1,
        catalog_item: catalog_service
      )

      order.save!
      order.transition_to!(:pending)
      order.transition_to!(:confirmed)
      order.transition_to!(:in_progress)

      broadcast_now_order_today([order.id])
    end
  end
end
