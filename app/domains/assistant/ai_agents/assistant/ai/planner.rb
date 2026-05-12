# frozen_string_literal: true

module Assistant
  module AI
    class Planner
      def initialize(chat)
        @chat    = chat
        @session = SessionStore.load(chat)
      end

      def plan(user_message, intents)
        tasks = PlannerDecomposer.decompose(user_message, intents)

        if tasks.empty?
          Broadcaster.assistant(@chat, "I couldn't break this down — try one at a time.")
          return
        end

        plan_state = {
          tasks: tasks,
          current: 0,
          results: [],
          awaiting_confirm: true
        }

        SessionStore.save(@chat, active_plan: plan_state)
        Broadcaster.assistant(@chat, plan_summary(tasks))
      end

      def resume(user_message)
        plan_state = (@session[:active_plan] || {}).deep_symbolize_keys

        if plan_state[:awaiting_confirm]
          handle_confirmation(plan_state, user_message)
        elsif plan_state[:active_agent]
          delegate_to_active_task(plan_state, user_message)
        else
          execute_next_task(plan_state)
        end
      end

      private

      def handle_confirmation(plan_state, user_message)
        unless Assistant::BaseAgent.affirmative?(user_message)
          cancel_plan
          return
        end

        plan_state[:awaiting_confirm] = false
        SessionStore.save(@chat, active_plan: plan_state)
        execute_next_task(plan_state)
      end

      def cancel_plan
        SessionStore.clear!(@chat, :active_plan)
        Broadcaster.assistant(@chat, "Plan cancelled. What would you like to do?")
      end

      def execute_next_task(plan_state)
        if plan_state[:current] >= plan_state[:tasks].size
          SessionStore.clear!(@chat, :active_plan)
          Broadcaster.assistant(@chat, plan_complete_summary(plan_state[:results]))
          return
        end

        task        = plan_state[:tasks][plan_state[:current]]
        task        = task.deep_symbolize_keys if task.respond_to?(:deep_symbolize_keys)
        agent_sym   = task[:agent].to_sym
        agent_class = Router::TASK_MAP.fetch(agent_sym)
        agent       = agent_class.new
        result      = agent.advance_with_params(task[:params] || {})

        # Plan-level "yes" already confirmed the batch. If a confirm-requiring
        # agent paused at :confirming, auto-advance it past confirmation.
        if pending_confirmation?(result)
          result = agent.advance("yes")
        end

        handle_task_result(plan_state, task, agent_sym, result)
      rescue Assistant::NeedsClarification => e
        task      = plan_state[:tasks][plan_state[:current]]
        task      = task.deep_symbolize_keys if task.respond_to?(:deep_symbolize_keys)
        pause_for_input(plan_state, task[:agent].to_sym, e.agent_state, e.reply)
      end

      def delegate_to_active_task(plan_state, user_message)
        agent_sym   = plan_state[:active_agent].to_sym
        agent_class = Router::TASK_MAP.fetch(agent_sym)
        result      = agent_class.new(plan_state[:agent_state] || {}).advance(user_message)
        task        = plan_state[:tasks][plan_state[:current]]
        task        = task.deep_symbolize_keys if task.respond_to?(:deep_symbolize_keys)
        handle_task_result(plan_state, task, agent_sym, result)
      rescue Assistant::NeedsClarification => e
        pause_for_input(plan_state, agent_sym, e.agent_state, e.reply)
      end

      def handle_task_result(plan_state, _task, agent_sym, result)
        result = result.deep_symbolize_keys if result.respond_to?(:deep_symbolize_keys)

        if result[:done] && result[:action]
          outcome               = ToolExecutor.run(result[:action], result[:params])
          plan_state[:results] << {task: agent_sym, summary: result[:summary], ok: outcome.ok?}
          plan_state[:current] += 1
          plan_state.delete(:active_agent)
          plan_state.delete(:agent_state)
          thread_context_forward(plan_state, outcome)
          SessionStore.save(@chat, active_plan: plan_state)
          execute_next_task(plan_state)
        elsif result[:done]
          plan_state[:results] << {task: agent_sym, summary: result[:summary] || result[:reply], ok: true}
          plan_state[:current] += 1
          plan_state.delete(:active_agent)
          plan_state.delete(:agent_state)
          SessionStore.save(@chat, active_plan: plan_state)
          execute_next_task(plan_state)
        else
          pause_for_input(plan_state, agent_sym, result[:agent_state], result[:reply])
        end
      end

      def pause_for_input(plan_state, agent_sym, agent_state, reply)
        plan_state[:active_agent] = agent_sym
        plan_state[:agent_state]  = agent_state
        SessionStore.save(@chat, active_plan: plan_state)
        Broadcaster.assistant(@chat, reply)
      end

      def thread_context_forward(plan_state, outcome)
        return unless outcome.respond_to?(:ok?) && outcome.ok?

        customer = customer_from(outcome.payload)
        return unless customer.respond_to?(:code)

        plan_state[:tasks][plan_state[:current]..].each do |t|
          t                            = t.deep_symbolize_keys if t.respond_to?(:deep_symbolize_keys)
          t[:params]                 ||= {}
          t[:params][:customer_code] ||= customer.code
        end
      end

      def customer_from(payload)
        return payload if payload.is_a?(Customer::Record)
        return nil unless payload.is_a?(Hash)

        payload[:customer] ||
          (payload[:order].respond_to?(:customer) && payload[:order].customer) ||
          nil
      end

      def plan_summary(tasks)
        lines = ["I'll run the following tasks in order:"]
        tasks.each_with_index do |task, i|
          task = task.deep_symbolize_keys if task.respond_to?(:deep_symbolize_keys)
          lines << "  #{i + 1}. #{task[:agent].to_s.humanize} — #{summarise_params(task[:params] || {})}"
        end
        lines << ""
        lines << "Reply yes to confirm all, or no to cancel."
        lines.join("\n")
      end

      def plan_complete_summary(results)
        lines = ["All tasks completed:"]
        results.each_with_index do |r, i|
          r = r.deep_symbolize_keys if r.respond_to?(:deep_symbolize_keys)
          lines << "  #{i + 1}. #{r[:summary]}"
        end
        lines.join("\n")
      end

      def summarise_params(params)
        params.map { |k, v| "#{k}: #{format_param_value(v)}" }.join(", ")
      end

      def format_param_value(value)
        value.is_a?(Array) ? value.join(", ") : value.to_s
      end

      def pending_confirmation?(result)
        return false unless result.is_a?(Hash)
        return false if result[:done]
        return false unless result[:agent_state]

        state = result[:agent_state][:state] || result[:agent_state]["state"]
        state.to_s == "confirming"
      end
    end
  end
end
