# frozen_string_literal: true

module ReAct
  module Infrastructure
    module LLM
      # Ports::ChatSession over an acts_as_chat record (spec §6.2, design
      # §4.1). Construction wires the system prompt (once), the halt
      # adapters, and the tool_success stamping callback. RubyLLM errors
      # become Failure[:llm_error] here and nowhere else.
      class ActsAsChatSession < Domain::Ports::ChatSession
        include Dry::Monads[:result]

        def self.factory
          lambda do |chat, config:, gate:, signal:|
            new(chat:, config:, gate:, signal:)
          end
        end

        def initialize(chat:, config:, gate:, signal:,
                       breaker: Domain::FailureBreaker.new,
                       projection: Persistence::TrajectoryProjection)
          super()
          @chat       = chat
          @config     = config
          @gate       = gate
          @signal     = signal
          @breaker    = breaker
          @projection = projection
          @outcomes   = []
          wire!
        end

        def first_or_continue
          fresh? ? guard { @chat.ask(@chat.goal) } : continue
        end

        def continue
          guard { @chat.complete }
        end

        private

        # A brand-new chat has no user messages at all — everything else
        # (an ordinary next root turn via ReAct.run's persist_plain_message,
        # or a reused specialist's new goal via AgentTool#reuse) already
        # persists its own turn's user message before #first_or_continue
        # ever runs, so #continue (plain @chat.complete, resending full
        # history) is always the right call once any user message exists.
        def fresh?
          @chat.messages.where(role: "user").none?
        end

        def guard
          yield
          Success()
        rescue RubyLLM::Error => e
          Failure[:llm_error, e.message.to_s]
        end

        def wire!
          # ruby_llm's assume_model_exists is a transient attr_accessor, never
          # persisted — set once at spawn time (ReAct.spawn/AgentTool#spawn's
          # with_model call), it's gone the moment this chat is next loaded
          # fresh from the DB (every resumed turn: ChatJob's per-job
          # `Chat.find`-style resolve_chat). Without re-setting it here before
          # the first `to_llm` touch below, any agent declared with
          # assume_model_exists: true (a model outside ruby_llm's own
          # registry, e.g. AssistantAgent's deepseek-v4-pro) raises
          # RubyLLM::ModelNotFoundError on every turn after the first.
          @chat.assume_model_exists = @config.assume_model_exists

          @chat.with_instructions(Application::Prompt.system_for(@config)) if needs_instructions?
          @chat.with_schema(@config.output_schema) if @config.output_schema
          @chat.on_tool_call { |tool_call| @current_tool_call_id = tool_call.id }
          @chat.with_tools(*adapters, replace: true)
          # RubyLLM::ActiveRecord::ChatMethods#on_end_message CHAINS onto whatever
          # callback the underlying chat already had, rather than replacing it —
          # harmless for a chat that's only ever wire!d once per process (the
          # AgentRunJob norm: a fresh Chat.find per job). But a caller that reuses
          # the SAME in-memory Chat object across multiple ReAct.run calls (a
          # multi-turn console/staff conversation — see config/console_chat.rb's
          # `ask`) constructs a new ActsAsChatSession, hence a new wire!, on every
          # turn: each one stacks another stamp_tool_success closure bound to that
          # turn's own (by-then-stale) @outcomes queue. Every future message then
          # replays the ENTIRE stack of stale closures too, each defaulting a
          # false "unknown tool" stamp onto an unrelated, still-genuinely-pending
          # marker row before the current session's closure runs — corrupting
          # pending_marker lookups for any later gate/elicitation on that chat.
          # The active_session pointer makes every closure but the newest a no-op.
          @chat.instance_variable_set(:@re_act_active_session, self)
          @chat.on_end_message { |message| stamp_tool_success(message) }
        end

        def needs_instructions?
          @chat.messages.where(role: "system").none?
        end

        def adapters
          @config.tools.map do |port|
            Tools::RubyLLMToolAdapter.new(
              port,
              chat: @chat,
              policy: @config.policy,
              gate: @gate,
              signal: @signal,
              breaker: @breaker,
              projection: @projection,
              on_outcome: method(:record_outcome),
              current_tool_call_id: -> { @current_tool_call_id }
            )
          end
        end

        def record_outcome(outcome)
          @outcomes << outcome
        end

        # Runs on the AR-level on_end_message, which CHAINS after the gem's
        # persistence callback — the :tool row is already persisted here.
        # Outcomes queue in execution order; tool rows persist in the same
        # order. Empty queue = the gem's unknown-tool error path persisted a
        # row our adapter never saw — that IS a failed observation (§6.3).
        #
        # Guarded to a no-op unless this is still the chat's ACTIVE session —
        # see the wire! comment: stale sessions from earlier ReAct.run calls on
        # this same in-memory chat stay chained underneath and would otherwise
        # still fire here, each stamping the wrong (already-drained) queue.
        def stamp_tool_success(message)
          return unless @chat.instance_variable_get(:@re_act_active_session).equal?(self)
          return unless message&.role.to_s == "tool"

          outcome = @outcomes.empty? ? false : @outcomes.shift
          return if outcome.nil?

          @chat.messages.where(role: "tool").order(:id).last&.update_column(:tool_success, outcome)
        end
      end
    end
  end
end
