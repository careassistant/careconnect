# frozen_string_literal: true

# Offline driver for ReAct integration specs: a real ChatSession that
# persists exactly what ruby_llm would — assistant + ToolCall rows, then the
# REAL RubyLLMToolAdapter execution and its :tool result row — without any
# LLM. Scripts are keyed by agent class name; the turn cursor is the chat's
# assistant-message count, so a resumed chat continues at the right turn.
module ReActScripted
  class Session < ReAct::Domain::Ports::ChatSession
    include Dry::Monads[:result]

    class << self
      def scripts = @scripts ||= {}

      # turns: array of {tool: "name", args: {"k" => "v"}} | {final: "text"}
      def script(agent_class_name, turns) = scripts[agent_class_name.to_s] = turns

      def reset! = scripts.clear

      def factory
        ->(chat, config:, gate:, signal:) { new(chat:, config:, gate:, signal:) }
      end
    end

    def initialize(chat:, config:, gate:, signal:)
      super()
      @chat   = chat
      @config = config
      @gate   = gate
      @signal = signal
    end

    def first_or_continue = step

    def continue = step

    private

    def step
      turns  = self.class.scripts.fetch(@chat.agent) { raise "no script for #{@chat.agent}" }
      # kind: nil excludes tagged host-transcript-only rows (confirmation/decision,
      # ReAct::Message::TAGGED_KINDS) — they're real assistant/user messages for
      # display, but never a turn this fake session itself produced.
      cursor = @chat.messages.where(role: "assistant", kind: nil).count
      turn   = turns.fetch(cursor) { raise "script for #{@chat.agent} exhausted at turn #{cursor}" }

      case turn
      in {final: String => text} then @chat.messages.create!(role: "assistant", content: text)
      in {tool: String => tool_name, args: Hash => args} then run_tool(tool_name, args)
      end
      Success()
    end

    def run_tool(tool_name, args)
      message   = @chat.messages.create!(role: "assistant", content: "calling #{tool_name}")
      tool_call = message.tool_calls.create!(
        tool_call_id: "tc-#{SecureRandom.hex(4)}", name: tool_name, arguments: args
      )
      outcomes  = []
      halt      = adapter_for(tool_name, tool_call, outcomes).execute(**args.symbolize_keys)
      @chat.messages.create!(
        role: "tool",
        content: halt.content.to_s,
        assistant_tool_call_id: tool_call.id,
        tool_success: outcomes.last
      )
    end

    def adapter_for(tool_name, tool_call, outcomes)
      port = @config.tools.find { |candidate| candidate.name == tool_name } ||
        raise("agent #{@chat.agent} has no tool '#{tool_name}'")
      ReAct::Infrastructure::Tools::RubyLLMToolAdapter.new(
        port,
        chat: @chat,
        policy: @config.policy,
        gate: @gate,
        signal: @signal,
        breaker: ReAct::Domain::FailureBreaker.new,
        projection: ReAct::Infrastructure::Persistence::TrajectoryProjection,
        on_outcome: ->(outcome) { outcomes << outcome },
        current_tool_call_id: -> { tool_call.tool_call_id }
      )
    end
  end
end
