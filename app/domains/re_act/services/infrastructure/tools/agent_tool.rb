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
          in Success(Domain::RunOutcome::Completed) then Success(marshal(child))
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
        # the existing child (spec §7.2).
        def find_or_spawn(context, goal, definition)
          existing = Chat.find_by(spawning_tool_call_id: context.tool_call.id)
          return existing if existing

          ensure_sequential!(context.chat)
          Chat.create!(
            parent: context.chat,
            spawning_tool_call: context.tool_call,
            account: context.chat.account,
            agent: definition.name,
            goal:,
            depth: context.chat.depth + 1,
            status: :pending
          ).tap { |chat| chat.with_model(definition.config.model) }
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
