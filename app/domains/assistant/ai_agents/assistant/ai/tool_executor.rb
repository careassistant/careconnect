# frozen_string_literal: true

module Assistant
  module AI
    # Action dispatch table — one public instance method per intent action.
    # Per-action methods are added in the agent's own task. ToolExecutor
    # never raises across the AI boundary for AR validation/lookup errors;
    # it returns Result(ok: false). Anything else bubbles to GoodJob.
    class ToolExecutor
      Result = Struct.new(:ok, :payload, :error, keyword_init: true) do
        def ok? = ok == true
      end

      def self.run(action, params = {})
        new.public_send(action, **params.to_h.symbolize_keys)
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => e
        Result.new(ok: false, error: e.message)
      end

      def start_walk_in_session(customer:, provider:, services:)
        payload = SessionOrchestrator.start!(customer: customer, provider: provider, services: services)
        Result.new(ok: true, payload: payload)
      end

      def create_customer(**attrs)
        record = Customer::Record.create!(attrs)
        Result.new(ok: true, payload: record)
      end

      def find_customer(query:)
        Result.new(ok: true, payload: Customer::Record.search(query).to_a)
      end

      def update_customer(code:, **attrs)
        record = Customer::Record.find_by!(code: code)
        record.update!(attrs)
        Result.new(ok: true, payload: record)
      end

      def add_order_item(order:, catalog_item:, quantity: 1)
        payload = OrderEditor.add!(order: order, catalog_item: catalog_item, quantity: quantity)
        Result.new(ok: true, payload: payload)
      end

      def remove_order_item(order_item:)
        payload = OrderEditor.remove!(order_item: order_item)
        Result.new(ok: true, payload: payload)
      end

      def issue_invoice(order:)
        Commerce::FinalizeOrderJob.new.perform(order_id: order.id)
        Result.new(ok: true, payload: { order: order.reload, invoice: order.reload.invoice })
      end

      def enqueue_customer(customer:, provider:)
        event = Calendar::Event.enqueue!(customer: customer, provider: provider)
        Result.new(ok: true, payload: event)
      end

      def finish_session(event:)
        payload = SessionOrchestrator.finish!(event: event)
        Result.new(ok: true, payload: payload)
      end
    end
  end
end
