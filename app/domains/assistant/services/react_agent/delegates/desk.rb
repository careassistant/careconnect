# frozen_string_literal: true

module Assistant
  class ReactAgent
    module Delegates
      # The read-only desk assistant (Assistant::DeskAgent) as a delegate —
      # platform-FAQ and open-ended/multi-metric analytics requests. Desk
      # runs its own internal RubyLLM tool loop and returns a finished
      # structured reply; options/charts ride along for the turn's final
      # envelope (Delegation keeps them out of the reasoning trail).
      class Desk < Base
        DESCRIPTION = <<~DESC.freeze
          Delegate to the read-only desk assistant for platform help/FAQ
          questions (how a Care Connect feature works) or open-ended/multi-
          metric analytics and report requests (e.g. "how's today going?",
          "revenue this week vs last week", "top services by revenue"). It has
          its own tools and composes a full answer in one call — do not also
          call the count/summary tools yourself for the same request.
          Arguments: query: string — the question, in natural language.
        DESC

        def call(action_input)
          query    = query_from(action_input)
          desk     = DeskAgent.resolve_for(chat)
          baseline = desk.messages.maximum(:id).to_i
          reply    = desk.ask(query).content
          DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

          {
            message: reply["message"],
            status: reply["status"],
            options: reply.is_a?(Hash) ? reply["options"] : nil,
            charts: reply.is_a?(Hash) ? reply["charts"] : nil
          }.compact
        end
      end
    end
  end
end
