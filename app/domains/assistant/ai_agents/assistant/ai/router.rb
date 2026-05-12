# frozen_string_literal: true

module Assistant
  module AI
    class Router
      # Wired up incrementally as agents land. Other intents land in Plans 2-4.
      TASK_MAP = {
        add_order:       Agents::AddOrderAgent,
        create_customer: Agents::CreateCustomerAgent,
        find_customer:   Agents::FindCustomerAgent,
        finish_session:  Agents::FinishSessionAgent,
        issue_invoice:   Agents::IssueInvoiceAgent,
        queue_customer:  Agents::QueueCustomerAgent,
        remove_order:    Agents::RemoveOrderAgent,
        update_customer: Agents::UpdateCustomerAgent,
        walk_in_session: Agents::WalkInSessionAgent
      }.freeze

      def initialize(chat)
        @chat    = chat
        @session = SessionStore.load(chat)
      end

      def route(user_message)
        assert_tenant!

        # Phase 6 (Plan 4): return Planner.new(@chat).resume(user_message) if @session[:active_plan]
        return resume_active_agent(user_message) if @session[:active_agent]

        classification = classify(user_message)
        dispatch(classification, user_message)
      end

      private

      def classify(user_message)
        # TODO: Phase 7: embedding fast-path against v2-trained centroids.
        # Per spec §5.4, Day 1 always falls through to the LLM classifier —
        # centroids today are trained on v1 domain labels, not v2 task intents.
        IntentClassifier.classify(user_message)
      end

      def resume_active_agent(user_message)
        agent_sym   = @session[:active_agent].to_sym
        agent_class = self.class::TASK_MAP[agent_sym]
        if agent_class.nil?
          return Broadcaster.assistant(@chat, "Lost the thread of the conversation — please start over.")
        end

        run_agent(agent_class, user_message, agent: agent_sym, state: @session[:agent_state])
      end

      def dispatch(classification, user_message)
        case classification[:intent]
        when :multi
          # Phase 6 (Plan 4): Planner.new(@chat).plan(user_message, classification[:intents])
          Broadcaster.assistant(@chat, "Multi-step requests aren't supported yet — try one at a time.")
        when :out_of_scope
          Broadcaster.assistant(@chat, OutOfScope.respond(user_message))
        else
          agent_sym   = classification[:intent]
          agent_class = self.class::TASK_MAP[agent_sym]
          return Broadcaster.assistant(@chat, OutOfScope.respond(user_message)) if agent_class.nil?

          run_agent(agent_class, user_message, agent: agent_sym)
        end
      end

      # Single rescue site for Assistant::NeedsClarification — must wrap the
      # agent's #advance call (where resolution raises) and the downstream
      # ToolExecutor.run inside #handle_result.
      def run_agent(agent_class, user_message, agent:, state: nil)
        result = agent_class.new(state || {}).advance(user_message)
        handle_result(result, agent: agent)
      rescue Assistant::NeedsClarification => e
        SessionStore.save(@chat, active_agent: agent, agent_state: e.agent_state)
        Broadcaster.assistant(@chat, e.reply)
      end

      def handle_result(result, agent:)
        if result[:done] && result[:action]
          outcome = ToolExecutor.run(result[:action], result[:params])
          SessionStore.clear!(@chat, :active_agent)
          Broadcaster.assistant(@chat, format_outcome(result[:summary], outcome))
        elsif result[:done]
          SessionStore.clear!(@chat, :active_agent)
          Broadcaster.assistant(@chat, result[:reply])
        else
          SessionStore.save(@chat, active_agent: agent, agent_state: result[:agent_state])
          Broadcaster.assistant(@chat, result[:reply])
        end
      end

      def format_outcome(summary, outcome)
        return summary if outcome.ok?

        "#{summary}\n\nCouldn't complete: #{outcome.error}"
      end

      def assert_tenant!
        expected = @chat.account&.current_tenant&.tenant_name
        return if expected.nil?  # tests without organization / tenant_name
        return if Apartment::Tenant.current == expected

        raise "Tenant mismatch: expected #{expected}, got #{Apartment::Tenant.current}"
      end
    end
  end
end
