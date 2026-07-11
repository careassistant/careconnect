# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Tools
      # Delegation (spec §7.2): a whole sub-agent behind the tool port. Built
      # from a registry name — resolution is lazy (call time), so load order
      # is irrelevant and one registered agent serves under many
      # orchestrators. decision is never LLM-authored (absent from the
      # schema); route_decision passes it when replaying the delegation
      # during a descent (spec §7.3).
      class AgentTool < Domain::Ports::Tool
        include Dry::Monads[:result]

        SCHEMA = {
          goal: {
            type: :string,
            description: "The complete, self-contained goal for the sub-agent — it sees nothing else",
            required: true
          }
        }.freeze

        def initialize(agent_ref:, description: nil, confirmable: false,
                       registry: ReAct::Agents::Registry, runner: nil)
          super()
          @agent_ref            = agent_ref.to_s
          @description_override = description
          @confirmable          = confirmable
          @registry             = registry
          @runner               = runner
        end

        def name = @agent_ref

        def description = @description_override || @registry.description_for(@agent_ref)

        def schema = SCHEMA

        def confirmable? = @confirmable

        def delegation? = true

        def call(context:, goal:, decision: nil)
          definition = @registry.resolve(@agent_ref)
          child      = find_or_spawn(context, goal, definition)
          ActiveSupport::Notifications.instrument(
            "re_act.delegate", parent_chat_id: context.chat.id, child_chat_id: child.id, agent_name: definition.name
          )

          case runner.call(chat: child, run_at: context.run_at, decision:)
          in Success(Domain::RunOutcome::Completed)
            # :active, not :completed — stays eligible for #find_or_spawn's reuse
            # path on the next delegation to this same specialist; only a
            # detected topic shift ever moves it to :closed (see find_or_spawn).
            child.active!
            Success(marshal(child))
          in Success(Domain::RunOutcome::Suspended => outcome) then Success(outcome)
          in Failure[reason, message] then Failure[:tool_error, "sub-agent failed (#{reason}): #{message}"]
          end
        end

        private

        # Resolved fresh per call (never memoized here): RunAgent's DI wiring
        # (ReAct::Import) resolves container keys AT CONSTRUCTION, so caching
        # this instance would bake in whatever the container held the first
        # time this tool delegated — poisoning spec-order-dependent stubs.
        # An explicitly injected @runner (constructor kwarg) is still honored.
        def runner = @runner || Application::RunAgent.new

        # Idempotent by spawning_tool_call — a resume descent MUST land on
        # the existing child (spec §7.2). Failing that, a prior :active child
        # of the SAME specialist is reused (goal continuity — see #reuse)
        # when the delegating chat's own subject hasn't shifted; otherwise
        # it's closed and a fresh child is spawned, same as before this
        # existed. Mirrors Assistant::ReactAgent::StepChat's step_chat
        # lifecycle for this tree's specialist chats.
        def find_or_spawn(context, goal, definition)
          existing = Chat.find_by(spawning_tool_call_id: context.tool_call.id)
          return existing if existing

          ensure_sequential!(context.chat)

          previous = previous_active_child(context.chat, definition.name)
          return reuse(previous, context, goal) if previous && !topic_shifted?(context.chat)

          previous&.close!
          spawn(context, goal, definition)
        end

        def previous_active_child(parent, agent_name)
          parent.sub_chats.where(agent: agent_name, status: :active).order(id: :desc).first
        end

        # Bi-encoder, no LLM call (Assistant::DiscourseContinuity — same tool
        # the v3 orchestrator uses for its own topic-shift discard). Compares
        # the delegating chat's own last two USER turns, not the specialist's
        # goal text, since the goal is an LLM-composed artifact that can
        # reword identically-topical requests. Fewer than two user turns on
        # record (e.g. two delegations to the same specialist within a single
        # staff turn) means there's nothing to compare yet — default to
        # continuation.
        def topic_shifted?(parent)
          previous, current = parent.messages.by(:user).untagged.order(:created_at, :id).last(2)
          return false if current.nil?

          Assistant::DiscourseContinuity.topic_shift?(previous.content, current.content)
        end

        # Same chat row, new turn: goal + spawning_tool_call move to this
        # delegation, but the message history (and the specialist's own
        # memory of it) is left untouched — that continuity is the point.
        # Persisting the new goal as a plain user message here (mirroring
        # ReAct.run's persist_plain_message for the root) is what lets
        # ActsAsChatSession#fresh? stay a simple "no user messages yet"
        # check: #first_or_continue never needs to notice the goal changed
        # and re-ask it, because by the time it runs, this turn's message is
        # already the last one in the transcript — the same shape a root
        # chat's second turn already has by then.
        def reuse(previous, context, goal)
          previous.update!(spawning_tool_call: context.tool_call, goal:)
          previous.messages.by(:user).create!(content: goal)
          previous
        end

        def spawn(context, goal, definition)
          Chat.create!(
            parent: context.chat,
            spawning_tool_call: context.tool_call,
            account: context.chat.account,
            agent: definition.name,
            goal:,
            depth: context.chat.depth + 1,
            status: :pending
          ).tap do |chat|
            config = definition.config
            chat.with_model(config.model, provider: config.provider, assume_exists: config.assume_model_exists)
          end
        end

        # Sequential-delegation invariant (spec §7.1): at most one child in
        # flight — what keeps pendings singular and the descent single-path.
        def ensure_sequential!(parent)
          return unless parent.sub_chats.exists?(status: Chat::IN_FLIGHT)

          raise Domain::Errors::ConcurrentDelegation,
            "chat #{parent.id} already has a delegation in flight"
        end

        # §10.4: the child's final answer becomes the parent's observation.
        # data marshalling joins Phase 5 with output_schema wiring — without
        # schemas a child's data is always empty.
        def marshal(child)
          final = Container[:projection].from(child).final_answer
          return "" unless final
          return final.text if final.data.empty?

          "#{final.text}\n#{final.data.to_json}"
        end
      end
    end
  end
end
