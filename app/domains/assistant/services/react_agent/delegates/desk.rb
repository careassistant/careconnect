# frozen_string_literal: true

module Assistant
  class ReactAgent
    module Delegates
      # The read-only desk assistant (Assistant::DeskAgent) as a delegate —
      # platform-FAQ and open-ended/multi-metric analytics requests. Desk
      # runs its own internal RubyLLM tool loop and returns a finished
      # structured reply; any extra keys beyond message/status (options,
      # charts, ...) ride along for the turn's final envelope untouched
      # (Delegation keeps them out of the reasoning trail).
      class Desk < Base
        DESCRIPTION = <<~DESC
          Delegate to the read-only desk assistant for platform help/FAQ
          questions (how a Care Connect feature works) or open-ended/multi-
          metric analytics and report requests (e.g. "how's today going?",
          "revenue this week vs last week", "top services by revenue"). It has
          its own tools and composes a full answer in one call — do not also
          call the count/summary tools yourself for the same request.
          Arguments: query: string — the question, in natural language.
        DESC
        ELICITATION = <<~EX
          Example — delegating an open-ended analytics question (free-text query, not structured args):
          Request: how's business been trending this month compared to last?
          {"thought": "Open-ended, multi-metric comparison — needs analysis, not a single tool.", "action": "ask_desk", "action_input": {"query": "How has business trended this month compared to last month?"}, "answer": ""}
          Observation: {"message": "Revenue is up 12% month-over-month, driven mainly by...", "status": "done"}
          {"thought": "Desk answered fully.", "action": "final_answer", "action_input": "", "answer": "Revenue is up 12% month-over-month, driven mainly by..."}
        EX

        def call(action_input)
          query    = query_from(action_input)
          desk     = DeskAgent.resolve_for(chat)
          baseline = desk.messages.maximum(:id).to_i
          reply    = desk.ask(query).content
          DeskAgent.attach_charts!(reply, desk: desk, since_id: baseline)

          # Every key forwarded; attach_charts! strips internal fields (e.g. chart_hint).
          reply.is_a?(Hash) ? reply.symbolize_keys.compact : {message: reply.to_s, status: "done"}
        end
      end
    end
  end
end
