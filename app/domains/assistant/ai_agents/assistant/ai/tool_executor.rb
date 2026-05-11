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
    end
  end
end
