# frozen_string_literal: true

module Assistant
  # Pure Ruby — no LLM. Wraps the v1 walk-in primitives in one transaction.
  # Reusable from controllers, jobs, and console.
  #
  # Returns a hash with :event, :order, :customer, :provider so callers
  # (ToolExecutor, WalkInSessionAgent) can forward context downstream.
  class SessionOrchestrator
    # rubocop:disable Metrics/MethodLength, Metrics/BlockLength
    def self.start_from_queue!(event:, provider:, services:)
      ActiveRecord::Base.transaction do
        event.update!(
          owner: provider,
          status: :in_session,
          starts_at: Time.zone.now,
          title: services.map(&:name).join(' ')
        )

        order = Commerce::Order.create!(
          created_by: event,
          customer: event.customer,
          attendant: provider,
          status: :draft
        )

        services.each do |service|
          order.line_items.build(
            kind: :service,
            description: service.name,
            unit_price: service.price,
            unit_qty: 1,
            catalog_item: service
          )
        end

        order.save!
        order.transition_to!(:pending)
        order.transition_to!(:confirmed)
        order.transition_to!(:in_progress)

        {
          event: event.reload,
          order: order.reload,
          customer: event.customer,
          provider: provider
        }
      end
    end
    # rubocop:enable Metrics/MethodLength, Metrics/BlockLength

    def self.finish!(event:)
      ActiveRecord::Base.transaction do
        event.duration = nil
        event.ends_at  = Time.zone.now
        event.status   = :occured
        event.save!(context: :queue)

        Calendar::CheckoutOrderJob.new.perform(event_booking_id: event.id)
        order = Commerce::Order.find_by!(created_by: event)

        {
          event: event.reload,
          order: order.reload,
          customer: event.customer,
          provider: event.owner
        }
      end
    end
  end
end
