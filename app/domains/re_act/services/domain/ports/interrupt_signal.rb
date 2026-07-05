# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      class InterruptSignal
        # :run | :pause | :halt | :superseded
        def status = raise NotImplementedError

        # Fence CAS at job start (spec §8.2 rule 1): Success() when this run's
        # token wins, Failure[:interrupted, msg] when a newer run holds the
        # fence. (Deviation from the §4.7 listing, which shows only #status —
        # RunAgent's acquire_fence needs a port method to call.)
        def acquire = raise NotImplementedError

        # The fencing token this signal was constructed with; delegations inherit
        # it so one root-scoped fence governs the whole tree (spec §8.2).
        def run_at = raise NotImplementedError
      end
    end
  end
end
