# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Generic delegation routing behind the DELEGATES registry — see
    # docs/assistant/react-agent-feature.md §11.
    #
    # Only message/status/error go back into the reasoning trail as the
    # Observation; options/charts are tracked here and surface once on the
    # turn's final envelope (they'd be noise in the trail).
    #
    # Shared instance state (owned here, read by ReactAgent#finalize):
    #   @delegate_options, @delegate_charts
    module Delegation
      extend ActiveSupport::Concern

      def delegate?(step)
        self.class.delegates.key?(step.action.to_sym)
      end

      def delegate(step)
        klass = self.class.delegates.fetch(step.action.to_sym)

        remember_delegate_extras(klass.new(chat: chat).call(step.action_input))
      end

      def remember_delegate_extras(result)
        @delegate_options = result[:options] if result[:options].present?
        @delegate_charts  = result[:charts] if result[:charts].present?

        result.slice(:message, :status, :error).compact
      end
    end
  end
end
