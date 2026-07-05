# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Gates
      # The default ConfirmationGate (spec §9.2): suspend-and-park. Pure —
      # the adapter acts on the decision; this object only decides.
      class SuspendingGate < Domain::Ports::ConfirmationGate
        def decision(action:, tool:, policy:) # rubocop:disable Lint/UnusedMethodArgument
          case policy.confirmation_mode
          when :never then :proceed
          when :all_actions then :suspend
          else tool.confirmable? ? :suspend : :proceed
          end
        end
      end
    end
  end
end
