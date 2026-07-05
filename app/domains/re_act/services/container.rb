# frozen_string_literal: true

module ReAct
  # Wiring (spec §3): application depends on ports; adapters register here.
  # Blocks are resolved per-request (no memoization); every key is
  # overridable with `stub` in specs.
  class Container
    extend Dry::Container::Mixin

    register(:breaker) { Domain::FailureBreaker.new }
    register(:registry) { Agents::Resolver.new }
    register(:gate) { Infrastructure::Gates::SuspendingGate.new }
    register(:session_factory) { Infrastructure::LLM::ActsAsChatSession.factory }
    register(:signal_factory) { Infrastructure::Signals::RedisFenceSignal.method(:new) }
    register(:projection) { Infrastructure::Persistence::TrajectoryProjection }
  end
end
