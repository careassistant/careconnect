# frozen_string_literal: true

module ReAct
  module Application
    module Signals
      # In-memory InterruptSignal for tests and CLI runs (spec §8.2 adapter
      # family). The fence handles TAKEOVER (newest run_at wins); the intent
      # handles USER INTENT (pause/halt) — same split as RedisFenceSignal.
      class AtomicSignal < Domain::Ports::InterruptSignal
        include Dry::Monads[:result]

        SUPERSEDED_MESSAGE = EnvelopeBuilder::SUPERSEDED_MESSAGE

        attr_reader :run_at, :fence

        def initialize(run_at:, fence: Fence.new)
          super()
          @run_at = run_at
          @fence  = fence
          @intent = :run
        end

        def acquire
          return Failure[:interrupted, SUPERSEDED_MESSAGE] unless fence.propose(run_at)

          Success()
        end

        def status
          return :superseded if fence.latest > run_at

          @intent
        end

        def pause!
          @intent = :pause
        end

        def halt!
          @intent = :halt
        end

        def run!
          @intent = :run
        end

        # CAS token store; share one Fence between two signals to simulate a
        # newer job superseding an older one.
        class Fence
          attr_reader :latest

          def initialize = @latest = 0.0

          # Write my run_at only if >= cached (spec §8.2 rule 1).
          def propose(run_at)
            return false if run_at < @latest

            @latest = run_at
            true
          end
        end
      end
    end
  end
end
