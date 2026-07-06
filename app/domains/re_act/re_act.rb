# frozen_string_literal: true

# Facade (spec §3): the host integrates at the job boundary (§8) and this
# envelope contract (§10). ReAct.compose arrives with Phase 4's AgentTool.
module ReAct
  class << self
    # → the §10.1 envelope hash.
    def run(chat:, run_at:, decision: nil)
      result = Application::RunAgent.new.call(chat:, run_at:, decision:)
      Application::EnvelopeBuilder.new.call(
        result,
        chat_id: chat.root.id,
        final_answer: final_answer_for(result, chat),
        pending: pending_context_for(result)
      ).to_h
    end

    # → a persisted pending root chat for the agent class (design §4.7).
    def spawn(agent_class, goal:, account:)
      config = agent_class.config
      Chat.transaction do
        Chat.create!(agent: agent_class.name, goal:, account:, depth: 0, status: :pending)
          .tap { |chat| chat.with_model(config.model) }
      end
    end

    private

    def final_answer_for(result, chat)
      return nil unless result.success? && result.value!.is_a?(Domain::RunOutcome::Completed)

      Container[:projection].from(chat).final_answer&.text
    end

    def pending_context_for(result)
      outcome = result.success? ? result.value! : nil
      return nil unless outcome.is_a?(Domain::RunOutcome::Suspended) && outcome.pending_chat_id

      pending   = Chat.find(outcome.pending_chat_id)
      tool_call = pending.pending_tool_call
      {
        chain: chain_for(pending),
        pending_tool: tool_call&.name,
        pending_args: tool_call&.arguments
      }
    end

    # Config names along the tree path, root → pending chat (spec §7.3 chain).
    def chain_for(chat)
      chain = []
      node  = chat
      while node
        chain.unshift(Container[:registry].agent_config_for(node).name)
        node = node.parent
      end
      chain
    end
  end
end
