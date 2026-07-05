# frozen_string_literal: true

require "timeout"

module ReAct
  module Infrastructure
    module Tools
      # One heartbeat's enforcement point (spec §6.2, design §4.2). Wraps a
      # Ports::Tool as a RubyLLM::Tool. Every branch returns halt(...) so
      # control always returns to RunAgent's checkpoints. Outcome protocol
      # (consumed by ActsAsChatSession's tool_success stamping): true =
      # success observation, false = error observation, nil = marker (no
      # real execution — projection skips the persisted tool row).
      class RubyLLMToolAdapter < RubyLLM::Tool
        include Dry::Monads[:result]

        # rubocop:disable Metrics/ParameterLists -- the §6.2 checkpoint sequence needs every collaborator
        def initialize(port, chat:, policy:, gate:, signal:, breaker:, projection:, on_outcome:,
                       current_tool_call_id: -> {})
          super()
          @port                 = port
          @chat                 = chat
          @policy               = policy
          @gate                 = gate
          @signal               = signal
          @breaker              = breaker
          @projection           = projection
          @on_outcome           = on_outcome
          @current_tool_call_id = current_tool_call_id
        end
        # rubocop:enable Metrics/ParameterLists

        def name = @port.name

        def description = @port.description

        def params_schema
          @params_schema ||= build_params_schema
        end

        def execute(**args)
          return marker_halt("superseded — standing down") if @signal.status == :superseded
          return failure_halt("not authorized for tool '#{name}'") unless @port.allowed?(tool_context)
          return suspend_halt if suspend?(args)
          if breaker_open?
            return failure_halt("tool '#{name}' disabled after repeated failures — use another approach")
          end

          run_validated(args)
        end

        private

        def tool_context
          Domain::Ports::ToolContext.new(
            chat: @chat,
            user: @chat.account,
            agent_name: @chat.agent.to_s,
            depth: @chat.depth,
            tool_call: resolve_tool_call,
            run_at: @signal.run_at
          )
        end

        def resolve_tool_call
          llm_id = @current_tool_call_id.call
          llm_id && ReAct::ToolCall.find_by(tool_call_id: llm_id)
        end

        def suspend?(args)
          action = Domain::Steps::Action.new(tool_name: name, arguments: args)
          @gate.decision(action:, tool: @port, policy: @policy) == :suspend
        end

        # Nothing executes; the chat parks. ruby_llm still persists the halt
        # content as a :tool message — the nil outcome leaves tool_success
        # unstamped so the projection skips that marker row (design §3.4).
        def suspend_halt
          @chat.awaiting_confirmation!
          marker_halt("awaiting confirmation for tool '#{name}'")
        end

        def breaker_open?
          @breaker.open_for?(name, @projection.from(@chat), @policy)
        end

        def run_validated(args)
          case contract.call(args)
          in Success(clean) then run_port(clean)
          in Failure[_, message] then failure_halt(message)
          end
        end

        def run_port(args)
          result = Timeout.timeout(@policy.step_timeout) { @port.call(context: tool_context, **args) }
          case result
          in Success(payload) then success_halt(payload)
          in Failure[_, message] then failure_halt(message.to_s)
          end
        rescue Timeout::Error
          failure_halt("tool '#{name}' timed out after #{@policy.step_timeout}s")
        end

        def contract
          @contract ||= Application::Contracts::ActionContract.for(@port.schema)
        end

        def build_params_schema
          properties = @port.schema.to_h do |param, spec|
            [param.to_s, {"type" => spec.fetch(:type, :string).to_s, "description" => spec[:description]}.compact]
          end
          required   = @port.schema.select { |_, spec| spec[:required] }.keys.map(&:to_s)
          {
            "type" => "object",
            "properties" => properties,
            "required" => required,
            "additionalProperties" => false,
            "strict" => true
          }
        end

        def success_halt(payload)
          @on_outcome.call(true)
          halt(payload.is_a?(String) ? payload : payload.to_json)
        end

        def failure_halt(message)
          @on_outcome.call(false)
          halt(message)
        end

        def marker_halt(message)
          @on_outcome.call(nil)
          halt(message)
        end
      end
    end
  end
end
