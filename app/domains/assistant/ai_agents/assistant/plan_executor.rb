# app/domains/assistant/ai_agents/assistant/plan_executor.rb
# frozen_string_literal: true

module Assistant
  class PlanExecutor
    DOMAIN_TOOL_MAP = {
      "customer" => Customer::SubAgentTool,
      "provider" => Provider::SubAgentTool,
      "calendar" => Calendar::SubAgentTool,
      "commerce" => Commerce::SubAgentTool,
      "conversational" => ConversationalSubAgentTool
    }.freeze

    def initialize(plan)
      @plan = plan
      @chat = plan.chat
    end

    def run
      guard_tenant!
      @plan.running!

      loop do
        runnable = @plan.next_runnable_steps
        break if runnable.empty?

        runnable.each { |step| execute_step(step) }
        break if @plan.reload.paused?

        @plan.reload
        break if @plan.all_completed?
      end

      synthesize_and_broadcast if @plan.reload.all_completed?
    rescue => e
      @plan.failed!
      @chat.add_message(
        role: :assistant,
        content: "An unexpected error stopped your workflow: #{e.message}. Please try again."
      )
      raise
    end

    private

    def guard_tenant!
      expected = @plan.account.organizations.first&.tenant_name
      actual   = Apartment::Tenant.current
      return if expected.blank?

      raise "Tenant mismatch: expected #{expected}, got #{actual}" if expected != actual
    end

    def execute_step(step)
      @plan.mark_step!(step["id"], status: :running)

      tool_class = DOMAIN_TOOL_MAP.fetch(step["domain"])
      tool       = tool_class.new(chat: @chat)
      response   = tool.execute(query: step["query"], query_state: "initialise")

      raw     = response.is_a?(RubyLLM::Tool::Halt) ? response.content : response.to_s
      content = raw.is_a?(String) ? raw : raw.to_json
      parsed  = begin
        JSON.parse(content)
      rescue JSON::ParserError
        {}
      end
      message = parsed["message"].presence || content

      case parsed["status"]
      when "done"
        @plan.mark_step!(step["id"], status: :completed, result: content)
        broadcast_progress(step, :completed, message)
      when "unfulfilled"
        @plan.mark_step!(step["id"], status: :failed, result: content, error: message)
        pause_and_notify(step, message)
      else
        # need feedback, waiting confirmation, idle, or any other non-terminal status
        @plan.mark_step!(step["id"], status: :paused, result: content)
        pause_and_notify(step, message)
      end
    rescue => e
      @plan.mark_step!(step["id"], status: :failed, error: e.message)
      pause_and_notify(step, e.message)
    end

    def pause_and_notify(step, error_message)
      @plan.paused!
      completed = @plan.steps.count { |s| s["status"] == "completed" }
      total     = @plan.steps.size
      failed_n  = @plan.steps.index { |s| s["id"] == step["id"] }.to_i + 1

      content = <<~MSG.strip
        Step #{failed_n} (#{step["domain"]} — #{step["intent"]}) failed: #{error_message}

        Progress: #{completed}/#{total} steps completed.

        Reply **retry** to continue from step #{failed_n}, or **cancel** to stop.
      MSG

      @chat.add_message(role: :assistant, content:)
    end

    def synthesize_and_broadcast
      @plan.completed!

      results = @plan.steps.map.with_index(1) do |s, i|
        "Step #{i} (#{s["intent"]}): #{extract_message(s["result"])}"
      end

      last_toon = @plan.steps.reverse.lazy.filter_map do |s|
        next unless s["result"]

        parsed = begin
          JSON.parse(s["result"])
        rescue JSON::ParserError
          {}
        end
        parsed.dig("data", "toon")
      end.first

      content  = results.join("\n")
      content += "\n\n#{last_toon}" if last_toon.present?

      @chat.add_message(role: :assistant, content:)
    end

    def extract_message(result_json)
      return result_json.to_s if result_json.blank?

      parsed = begin
        JSON.parse(result_json)
      rescue JSON::ParserError
        {}
      end
      parsed["message"].presence || result_json.to_s
    end

    def broadcast_progress(step, status, message)
      ChatChannel.broadcast_to(
        @chat.account,
        {
          thinking: false,
          step_progress: {
            step_id: step["id"],
            domain: step["domain"],
            intent: step["intent"],
            status: status.to_s,
            message:
          }
        }
      )
    end
  end
end
