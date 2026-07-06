# frozen_string_literal: true

module ReAct
  # Wiring (spec §3): application depends on ports; adapters register here.
  # Blocks are resolved per-request (no memoization); every key is
  # overridable via constructor injection (ReAct::Import / RunAgent kwargs),
  # which is how specs substitute test doubles.
  class Container
    extend Dry::Container::Mixin

    register(:breaker) { Domain::FailureBreaker.new }
    register(:registry) { Agents::Resolver.new }
    register(:gate) { Infrastructure::Gates::SuspendingGate.new }
    register(:session_factory) { Infrastructure::LLM::ActsAsChatSession.factory }
    register(:signal_factory) { Infrastructure::Signals::RedisFenceSignal.method(:new) }
    register(:projection) { Infrastructure::Persistence::TrajectoryProjection }
    register(:decision_applier) { Application::ApplyDecision.new }
  end
end
