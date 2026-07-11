# frozen_string_literal: true

# Facade (spec §3): the host integrates at the job boundary (§8) and this
# envelope contract (§10). ReAct.compose arrives with Phase 4's AgentTool.
module ReAct
  # Composed agents get real constants here so chats.agent can constantize
  # on resume (design §5.3 — supersedes spec §4.5's ephemeral compose).
  module Composed; end

  class << self
    include Dry::Monads[:result]

    # → the §10.1 envelope hash. Callers only ever have one thing to say:
    # `message`. A parked chat (awaiting_confirmation/awaiting_input/blocked)
    # treats it as the decision that resolves the pending gate/question; any
    # other chat treats it as an ordinary next turn — persisted as a normal
    # user message (no `kind` tag) before advancing, same as a fresh reply the
    # caller used to have to write themselves (see the old
    # `chat.messages.by(:user).create!(...)` + `ReAct.run(chat:, run_at:)`
    # two-step call sites this replaces).
    def run(chat:, run_at:, message: nil, &on_turn)
      return superseded_envelope(chat) if stale?(chat, run_at)

      decision = message if chat.root.resumable?
      persist_plain_message(chat:, message:) if message && decision.nil?

      # Captured before the call, not after: RunAgent may spend real wall-clock
      # time (LLM/tool calls) advancing the trajectory before returning, so a
      # decision message written with `Time.current` AFTER the call would sort
      # later than the very steps it authorized (chat.rb's debug ordering and
      # every other `order(:created_at, :id)` query included). Stamping the
      # moment the decision was received keeps it first regardless of how long
      # applying it takes.
      decided_at         = Time.current
      # &on_turn (optional) fires once per completed turn — the host's per-turn
      # UI channel (ReAct::ChatJob flushes ReAct::Broadcaster there). Omitted →
      # RunAgent's NOOP_LISTENER.
      run_args           = {chat:, run_at:, decision:}
      run_args[:on_turn] = on_turn if on_turn
      result             = Application::RunAgent.new.call(**run_args)
      record_decision(chat:, decision:, result:, decided_at:)

      envelope = Application::EnvelopeBuilder.new.call(
        result,
        chat_id: chat.root.id,
        final_answer: final_answer_for(result, chat),
        pending: pending_context_for(result)
      )
      record_suspension(chat:, envelope:)
      envelope.to_h
    end

    # → a persisted pending root chat for the agent class (design §4.7).
    def spawn(agent_class, goal:, account:)
      config = agent_class.config
      Chat.transaction do
        Chat.create!(agent: agent_class.name, goal:, account:, depth: 0, status: :pending)
          .tap do |chat|
          chat.with_model(
            config.model,
            provider: config.provider,
            assume_exists: config.assume_model_exists
          )
        end
      end
    end

    # → the latest engaged root chat for this agent class and account, or nil.
    # Read-only: staleness/rollover policy stays with the host (spec §8) —
    # pair with `spawn` (and Chat#close!) when nothing usable comes back.
    def find_chat(agent_class, account:)
      Chat.engaged
        .where(agent: agent_class.name, account:, parent_id: nil)
        .order(:created_at, :id)
        .last
    end

    # rubocop:disable Metrics/ParameterLists -- design §5.3's full ad-hoc composition surface
    def compose(name:, model:, role:, elicitation:, description: nil,
                tools: [], agents: [], policy: {})
      const_name = name.to_s.underscore.camelize
      ensure_composable!(name, const_name)

      klass = Class.new(Agents::Base)
      Composed.const_set(const_name, klass)   # named BEFORE registration — chats.agent needs the constant path
      klass.description(description || "Composed agent '#{name}'")
      klass.model(model)
      klass.role(role)
      klass.elicitation(elicitation)
      tools.each { |port| klass.tool(port) }
      agents.each { |ref| klass.sub_agent(ref) }
      klass.policy(**policy)
      klass.agent_name(name)
      klass
    end
    # rubocop:enable Metrics/ParameterLists

    private

    # An ordinary next turn (chat isn't parked) — a real, untagged user
    # message, exactly like any message the LLM should see and respond to.
    def persist_plain_message(chat:, message:)
      chat.root.messages.by(:user).create!(content: message)
    end

    # A stale dispatch (an older run_at than one already accepted for this
    # chat) is rejected by RunAgent's own fence regardless (signal.acquire's
    # real CAS) — this is a cheap read-only peek so `run` can exit before
    # writing anything at all, rather than only guarding the plain-message
    # pre-write and still running the whole RunAgent pipeline just to get the
    # same superseded Failure back. InterruptSignal#status only reads (no CAS
    # write), so peeking here doesn't interfere with RunAgent's real acquire —
    # it just keeps a duplicate/late resume from writing anything before it's
    # discovered superseded (spec §8.2 rule 3: the loser writes nothing).
    def stale?(chat, run_at)
      Container[:signal_factory].call(root_chat_id: chat.root.id, run_at:).status == :superseded
    end

    # Same shape RunAgent's own signal.acquire would have produced had it run
    # (EnvelopeBuilder's Failure[:interrupted, SUPERSEDED_MESSAGE] branch) —
    # returned directly here so a dispatch already known stale never touches
    # RunAgent, decision recording, or suspension recording.
    def superseded_envelope(chat)
      Application::EnvelopeBuilder.new.call(
        Failure[:interrupted, Application::EnvelopeBuilder::SUPERSEDED_MESSAGE], chat_id: chat.root.id
      ).to_h
    end

    # A real, applied human decision (approve/deny/answer) becomes a normal-
    # looking role: user turn on the root — tagged so it's excluded from the
    # model's own history (Chat#order_messages_for_llm) and from trajectory
    # computation (TrajectoryProjection::SKIPPED_ROLES already covers "user").
    # The sweep's __expired__ decision isn't a real user answer (apply_decision.rb)
    # and result.failure? means nothing was actually applied — skip both.
    def record_decision(chat:, decision:, result:, decided_at:)
      return unless decision && decision != Application::ApplyDecision::EXPIRE
      return if result.failure?

      chat.root.messages.by(:user).create!(content: decision, kind: "decision", created_at: decided_at)
    end

    # The envelope's confirm/ask prompt is otherwise only ever computed and
    # handed back to the caller — never part of the persisted transcript.
    # Tagged role: assistant so it renders like a normal turn but stays
    # invisible to the model and to TrajectoryProjection's FinalAnswer
    # detection (both keyed on Message::TAGGED_KINDS).
    def record_suspension(chat:, envelope:)
      return unless %i[awaiting_confirmation awaiting_input].include?(envelope.status)

      chat.root.messages.by(:assistant).create!(content: envelope.message, kind: "confirmation")
    end

    def ensure_composable!(name, const_name)
      if Agents::Registry.names.include?(name.to_s)
        raise Agents::Registry::DuplicateName, "agent '#{name}' is already registered"
      end
      return unless Composed.const_defined?(const_name, false)

      raise Agents::Registry::DuplicateName, "ReAct::Composed::#{const_name} is already defined"
    end

    def final_answer_for(result, chat)
      return nil unless result.success? && result.value!.is_a?(Domain::RunOutcome::Completed)

      Container[:projection].from(chat).final_answer
    end

    def pending_context_for(result)
      outcome = result.success? ? result.value! : nil
      return nil unless outcome.is_a?(Domain::RunOutcome::Suspended) && outcome.pending_chat_id

      pending   = Chat.find(outcome.pending_chat_id)
      tool_call = pending.pending_tool_call
      {
        chain: chain_for(pending),
        pending_tool: tool_call&.name,
        pending_args: tool_call&.arguments,
        pending_message: confirmation_message_for(pending, tool_call)
      }
    end

    # The tool that resolved names to codes and generated the frozen args is
    # also the one best placed to phrase the confirmation prompt (it can look
    # up the real customer/provider behind those codes) — EnvelopeBuilder has
    # no business making that DB call itself.
    def confirmation_message_for(pending, tool_call)
      return nil unless tool_call

      config = Container[:registry].agent_config_for(pending)
      config.tools.find { |candidate| candidate.name == tool_call.name }&.confirmation_message(tool_call.arguments)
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
