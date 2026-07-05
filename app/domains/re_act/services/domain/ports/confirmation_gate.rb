# frozen_string_literal: true

module ReAct
  module Domain
    module Ports
      class ConfirmationGate
        # :proceed | :suspend — pure (spec §4.7).
        def decision(action:, tool:, policy:) = raise NotImplementedError
      end
    end
  end
end
