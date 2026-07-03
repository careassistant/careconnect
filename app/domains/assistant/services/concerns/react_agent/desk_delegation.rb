# frozen_string_literal: true

module Assistant
  class ReactAgent
    # Delegates to the read-only desk assistant (Assistant::DeskAgent) for
    # platform-FAQ and open-ended/multi-metric analytics requests — the
    # standard ReAct "sub-agent as tool" pattern. See
    # docs/assistant/react-agent-feature.md §11.
    #
    # Desk runs its own internal RubyLLM tool loop and returns a finished
    # structured reply; only message/status come back as the Observation —
    # options/charts are tracked separately (below) and only surface on the
    # turn's final answer (they'd just be noise in the reasoning trail).
    #
    # Shared instance state (owned here, read by ReactAgent#finalize):
    #   @desk_options, @desk_charts
    module DeskDelegation
      extend ActiveSupport::Concern

      def ask_desk(action_input)
        query    = action_input.is_a?(Hash) ? action_input["query"].to_s : action_input.to_s
        desk     = DeskAgent.resolve_for(chat)
        baseline = desk.messages.maximum(:id).to_i
        reply    = desk.ask(query).content
        DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

        remember_desk_options(reply)
        remember_desk_charts(reply)
        {message: reply["message"], status: reply["status"]}.compact
      end

      def remember_desk_options(reply)
        options       = reply.is_a?(Hash) ? reply["options"] : nil
        @desk_options = options if options.present?
      end

      def remember_desk_charts(reply)
        charts       = reply.is_a?(Hash) ? reply["charts"] : nil
        @desk_charts = charts if charts.present?
      end
    end
  end
end
