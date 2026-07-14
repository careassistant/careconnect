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
          return failure_halt(ask_budget_message) if ask_budget_spent?
          if (preflight_error = preflight_error_for(args))
            return failure_halt(preflight_error)
          end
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
          action   = Domain::Steps::Action.new(tool_name: name, arguments: args)
          decision = @gate.decision(action:, tool: @port, policy: @policy)
          ActiveSupport::Notifications.instrument("re_act.gate", chat_id: @chat.id, tool_name: name, decision:)
          decision == :suspend
        end

        # Pre-park validation (Ports::Tool#preflight): args a confirmable tool
        # already knows can't execute become an immediate error observation —
        # the human is never asked to approve them, and the model corrects
        # within the same turn instead of after a wasted confirmation.
        def preflight_error_for(args)
          return nil unless @port.confirmable?

          @port.preflight(args.transform_keys(&:to_s))
        end

        # The role prompt's ask budget, enforced (design §11.4 hardening): the
        # current ask action is already persisted when this runs, so a spent
        # budget reads as count > budget, and the model gets an explicit
        # instruction to proceed on assumptions instead of a parked question.
        def ask_budget_spent?
          return false unless @port.elicitation?

          @projection.from(@chat).action_count_for(name) > @policy.ask_budget
        end

        def ask_budget_message
          "ask budget (#{@policy.ask_budget} per run) exhausted — do not ask again; proceed with an " \
            "explicit, stated assumption and list it in your final answer"
        end

        # Nothing executes; the chat parks. ruby_llm still persists the halt
        # content as a :tool message — the nil outcome leaves tool_success
        # unstamped so the projection skips that marker row (design §3.4).
        def suspend_halt
          @chat.awaiting_confirmation!
          marker_halt("awaiting confirmation for tool '#{name}'")
        end

        def breaker_open?
          tripped = @breaker.open_for?(name, @projection.from(@chat), @policy)
          if tripped
            ActiveSupport::Notifications.instrument(
              "re_act.breaker_trip", chat_id: @chat.id, scope: :tool, tool_name: name
            )
          end
          tripped
        end

        # The pre-checks in #execute only catch staleness discovered before
        # the tool starts — a newer dispatch can still take over the run_at
        # fence WHILE a leaf tool is executing (a slow write). Wrapping the
        # tool's own writes in a transaction and re-checking the fence
        # immediately after lets a superseded run discard everything it just
        # wrote — via ActiveRecord::Rollback — instead of leaving a completed
        # write behind for a dispatch that's already lost the fence.
        # #run_port deliberately returns a plain Result rather than halting
        # directly, so that decision can wait until we know whether the
        # transaction actually committed.
        #
        # Delegation tool calls skip this wrap — same reasoning that already
        # exempts them from the step_timeout below: a child run legitimately
        # spans its own multi-turn loop (every leaf write already gets this
        # same protection independently, one level down, inside the child's
        # own RubyLLMToolAdapter instances), so wrapping the whole delegation
        # in one outer transaction would hold a single Postgres transaction
        # open for that entire nested run for no protection this doesn't
        # already provide piecemeal.
        def run_validated(args)
          return finalize_outcome(run_port(args)) if @port.delegation?

          outcome = Chat.transaction do
            computed = run_port(args)
            raise ActiveRecord::Rollback if @signal.status == :superseded

            computed
          end

          return marker_halt("superseded — standing down") if outcome.nil?

          finalize_outcome(outcome)
        end

        # Just the work — contract validation through the port's own call —
        # as a plain Success/Failure. Never halts and never records an
        # #on_outcome directly, so nothing is reported twice if
        # #run_validated ends up rolling this back instead of finalizing it.
        def run_port(args)
          case contract.call(normalize_codes(args))
          in Success(clean) then instrumented_execute(clean)
          in Failure[_, message] then Failure[:tool_error, message]
          end
        rescue Timeout::Error
          Failure[:tool_error, "tool '#{name}' timed out after #{@policy.step_timeout}s"]
        end

        # Role prompts teach codes as "#C..." display strings; models
        # occasionally pass the prefix through. Raw codes never contain '#',
        # so strip it at the boundary instead of burning a corrective
        # observation (and a breaker strike) per slip — the same
        # normalization Tools::Query::Spec applies to its person filters.
        def normalize_codes(args)
          args.to_h do |key, value|
            next [key, value] unless key.to_s.match?(/_codes?\z/)

            [key, value.is_a?(Array) ? value.map { |v| strip_code(v) } : strip_code(value)]
          end
        end

        def strip_code(value)
          value.is_a?(String) ? value.strip.delete_prefix("#") : value
        end

        def finalize_outcome(result)
          case result
          in Success(Domain::RunOutcome::Suspended => outcome) then propagate_halt(outcome)
          in Success(payload) then success_halt(payload)
          in Failure[_, message] then failure_halt(message.to_s)
          end
        end

        def instrumented_execute(args)
          ActiveSupport::Notifications.instrument("re_act.tool_call", chat_id: @chat.id, tool_name: name) do |payload|
            result             = execute_port(args)
            payload[:success]  = result.success?
            result
          end
        end

        # Delegations run un-timed: a child run legitimately outlasts one tool-call
        # budget and carries its own max_steps/breaker guards (design §3.3).
        def execute_port(args)
          return @port.call(context: tool_context, **args) if @port.delegation?

          Timeout.timeout(@policy.step_timeout) { @port.call(context: tool_context, **args) }
        end

        # A suspension below is an unfinished action, not feedback (spec §7.2): park
        # this chat and leave the Action pending via the nil-outcome marker — the
        # exact mechanics of the gate's park.
        def propagate_halt(outcome)
          if outcome.pending_chat_id == @chat.id
            @chat.awaiting_input!
            marker_halt("awaiting user input")
          else
            @chat.blocked!
            marker_halt("delegation to '#{name}' suspended — a human is needed upstream")
          end
        end

        def contract
          @contract ||= Application::Contracts::ActionContract.for(@port.schema)
        end

        def build_params_schema
          properties = @port.schema.to_h { |param, spec| [param.to_s, property_for(spec)] }
          required   = @port.schema.select { |_, spec| spec[:required] }.keys.map(&:to_s)
          {
            "type" => "object",
            "properties" => properties,
            "required" => required,
            "additionalProperties" => false,
            "strict" => true
          }
        end

        def property_for(spec)
          type              = spec.fetch(:type, :string).to_s
          json_type         = type == "string_or_hash" ? %w[string object] : type
          property          = {"type" => json_type, "description" => spec[:description]}.compact
          property["items"] = {"type" => "string"} if type == "array"
          property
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
