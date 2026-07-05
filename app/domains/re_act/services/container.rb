# frozen_string_literal: true

module ReAct
  # Wiring (spec §3): application depends on ports; adapters register here.
  # Blocks are resolved per-request (no memoization), so placeholders raise at
  # resolve time, not boot time — and only if something actually asks for them.
  class Container
    extend Dry::Container::Mixin

    register(:breaker) { Domain::FailureBreaker.new }

    register(:registry) { raise NotImplementedError, "agent registry arrives in Phase 3" }
    register(:gate) { raise NotImplementedError, "confirmation gates arrive in Phase 3" }
    register(:session_factory) { raise NotImplementedError, "ActsAsChatSession arrives in Phase 3" }
    register(:signal_factory) { raise NotImplementedError, "RedisFenceSignal arrives in Phase 3" }
    register(:projection) { raise NotImplementedError, "TrajectoryProjection arrives in Phase 3" }
  end
end
