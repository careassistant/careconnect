# frozen_string_literal: true

module ReAct
  class ChatJob < ApplicationJob # rubocop:disable Metrics/ClassLength
    queue_as :re_act
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    # A static descriptor, not per-turn intent: the root assistant chat is an
    # open-ended conversation, so its goal column can't hold "what the staff
    # wants" without going stale. Each turn — including the first — travels
    # as a user message instead (ReAct.run's persist_plain_message), so this
    # text never reaches the model (ActsAsChatSession only asks the goal on
    # a chat with zero user messages).
    ASSISTANT_GOAL = "Open-ended staff assistant conversation"

    # Anchored affirmatives only — "yes and book Bob" must never match. Mirrors
    # Assistant::ConfirmGate::AFFIRMATIVE's regex fast-path; ReAct keeps
    # confirmation regex-matched, never semantic/LLM-decided.
    AFFIRMATIVE = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i

    # Deterministic "abandon this chat" escape hatch — mirrors
    # Assistant::ConfirmGate.reset?'s exact-match check (message.strip == 'reset'), widened to
    # a couple of common synonyms. Anchored so "reset Bob's appointment" (a real request) never
    # matches — same anchoring rationale as AFFIRMATIVE above. ReAct keeps this regex-matched,
    # never semantic/LLM-decided, same rule as every other deterministic gate in this job.
    RESET = /\A\s*(reset|restart|start over)\s*[.!]?\s*\z/i

    # Bare "resume"/"retry"/"continue" — re-focuses and re-surfaces the oldest
    # parked task's stored prompt without re-running the engine (a parked chat
    # has no supported no-decision resume). Same anchoring rationale as RESET.
    RESUME = /\A\s*(resume|retry|continue)\s*[.!]?\s*\z/i

    RESET_REPLY = "Reset — closed."

    # Shown when the engine aborts (max_steps/max_depth/circuit_open/llm_error
    # — see ReAct::Domain::Policy, spec §5.2). The engine writes no message on
    # abort, so this host persists one; keep it generic — the technical reason
    # (envelope[:reason]/[:message]) is for logs, not the user.
    FAILURE_REPLY = "I couldn't finish that — please rephrase or start a new request."

    # Suspension states surfaced live as a prompt reply. paused is NOT here:
    # the engine's route_decision can't resolve a paused resume, so a
    # Resume/Cancel button would be a dead affordance — paused clears the trace.
    SUSPENSION_STATUSES = %i[awaiting_confirmation awaiting_input].freeze

    # String-keyed twin of SUSPENSION_STATUSES — chat.status (unlike the
    # envelope's symbol status) is a plain string column.
    PENDING_CHAT_STATUSES = %w[awaiting_confirmation awaiting_input].freeze

    # Confirm options carry yes/no VALUES so the frontend's hold-to-confirm
    # gesture fires (it keys on value "yes"/"no"); labels stay Approve/Deny.
    CONFIRM_OPTIONS = [
      {label: "Approve", value: "yes"}.freeze,
      {label: "Deny", value: "no"}.freeze
    ].freeze

    def perform(account_id, data)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        message = extract_message(data)
        broadcast_user_echo(message)

        if reset?(message)
          reset_chat(account)
        elsif resume?(message)
          resume_focused_parked(account)
        else
          run_scheduled_turn(account, message)
        end
      end
    end

    private

    def run_scheduled_turn(account, message)
      backfill_legacy_task(account)
      scheduler = ReAct::TaskScheduler.new(account:)
      routing   = scheduler.route(message)
      chat      = routing.chat
      message   = normalize_decision(chat, message)

      set_sentry_context(chat, message)
      # Flush the turn's touched records to the live UI as each turn
      # completes (ReAct::Broadcaster#push), and stream the turn's reasoning
      # trajectory as an ephemeral trace (broadcast-only, cleared when the
      # final answer lands).
      envelope = ReAct.run(chat:, run_at: Time.zone.now, message:) do |steps|
        Broadcaster.push
        broadcast_trace(steps)
      end
      scheduler.record_outcome(task: routing.task, envelope:)
      broadcast_outcome(chat, envelope)
      clear_fence(chat, envelope)
    end

    def reset?(message)
      RESET.match?(message.to_s)
    end

    def resume?(message)
      RESUME.match?(message.to_s)
    end

    # No engine re-run: a parked chat has no supported no-decision resume.
    # Instead, re-focus the oldest parked task (so the scheduler's `open.first`
    # picks it up next) and re-broadcast the prompt already stored on its
    # chat, so the next yes/no routes to it.
    def resume_focused_parked(account)
      task = ReAct::Task.for_account(account).where(status: :parked).order(:updated_at, :id).first
      return broadcast_outcome_noop unless task

      task.touch # re-focus: becomes the scheduler's `open.first`
      message = suspension_message(task.root_chat)
      Assistant::ChatChannel.broadcast_to(
        Organization.current,
        thinking: false,
        reply: {
          id: message&.id,
          role: "assistant",
          content: {options: reparked_options(task.root_chat)},
          text: message&.content,
          time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
        }
      )
    end

    def reparked_options(chat)
      pending = chat.tree.find { |c| PENDING_CHAT_STATUSES.include?(c.status) }
      return CONFIRM_OPTIONS unless pending&.status == "awaiting_input"

      Array(pending.pending_tool_call&.arguments&.dig("options"))
    end

    def broadcast_outcome_noop
      Assistant::ChatChannel.broadcast_to(Organization.current, thinking: false, clear_trace: true)
    end

    # Oldest-first, so the first parked row the card surfaces is exactly the
    # task `resume` picks up (resume_focused_parked → oldest parked). The
    # shared `open` scope stays newest-first for the scheduler's `focused`
    # pick, so reorder here rather than flip the scope.
    def open_tasks_payload(account)
      ReAct::Task.for_account(account).open.reorder(:updated_at, :id)
        .map { |t| {id: t.id, label: t.label, status: t.status} }
    end

    # Mirrors Orchestrator#call's reset short-circuit (cancel_pending! -> add message ->
    # close), rebuilt on ReAct's own primitives:
    #   1. Signal any in-flight run to stop at its next loop checkpoint (RedisFenceSignal's
    #      :halt intent — checked every RunAgent#advance iteration, unlike the old system's
    #      Rails.cache polling this replaces).
    #   2. Persist the confirmation as a real message BEFORE closing, so it's the true last
    #      item in the transcript.
    #   3. Close!, which is already recursive over the whole tree — no manual sub-chat walk
    #      needed, unlike Orchestrator's close_dispatch!. Scoped by agent for the same reason
    #      ReAct.find_chat is: assistant_chats is shared with Assistant::Chat (design §3.2),
    #      whose rows carry no goal, so an unfiltered sweep would hand ReAct::Chat a row it
    #      doesn't own and trip its goal presence validation. Roots are always AssistantAgent
    #      (TaskScheduler#spawn) — sub-agent chats are reached through the tree, not this scope.
    #   4. Clear the fence/signal keys, same cleanup #clear_fence already does on a normal
    #      completion, so nothing lingers for whatever chat spawns next.
    # No engaged chat (fresh account, or already closed) is a no-op past the lookup — the
    # desired end state (no active chat) already holds, so the same confirmation broadcasts
    # idempotently rather than a different "nothing to reset" message.
    # Best-effort like the mechanism it replaces: an LLM call already in flight can't be
    # cancelled mid-request either way — only the step after it notices the halt.
    def reset_chat(account)
      chat        = ReAct::AssistantAgent.find_chat(account:)
      message_row = nil

      if chat
        Infrastructure::Signals::RedisFenceSignal.signal!(chat.id, :halt)
        message_row = chat.messages.create!(role: "assistant", content: RESET_REPLY)
        Chat.engaged.where(agent: AssistantAgent.name, account: account, parent: nil).map(&:close!)
        Infrastructure::Signals::RedisFenceSignal.clear!(chat.id)
      end

      Assistant::ChatChannel.broadcast_to(
        Organization.current,
        thinking: false,
        reply: {
          id: message_row&.id,
          role: "assistant",
          content: {},
          text: RESET_REPLY,
          time: ((message_row&.created_at || Time.zone.now).to_f * 1000).to_i
        }
      )
    end

    # The superseded loser writes nothing it no longer owns — including the
    # fence key the successor is running under (spec §8.2 rule 3).
    def clear_fence(chat, envelope)
      return unless ReAct::AgentRunJob::TERMINAL_STATUSES.include?(envelope[:status])
      return if envelope[:reason] == :superseded

      ReAct::Infrastructure::Signals::RedisFenceSignal.clear!(chat.root.id)
    end

    # The UI's expected first reply of a turn is its own message echoed back as
    # a role: user reply — that event clears the "sending…" bubble
    # (CareAppContext keys on reply.role == "user") and appends the user turn
    # to history. Assistant::Message does this via its after_create broadcast;
    # ReAct::Message has no broadcast callbacks by design, so the host echoes.
    # Fired before normalize_decision so staff see what they typed ("yes"),
    # not the canonical decision ("approve") it becomes.
    def broadcast_user_echo(message)
      return if message.blank?

      now = Time.zone.now
      Assistant::ChatChannel.broadcast_to(
        Organization.current,
        reply: {
          id: nil,
          role: "user",
          created_at: now,
          content: {},
          text: message,
          time: (now.to_f * 1000).to_i
        }
      )
    end

    # Ephemeral per-turn trajectory trace. Rides the existing ephemeral `reply`
    # seam: the frontend routes `content.status == "ephemeral"` to a live
    # preview and never appends it to history. Cumulative each turn — the
    # preview grows as the run progresses. The FinalAnswer is not part of the
    # trace; it arrives as the real reply (broadcast_final_answer).
    def broadcast_trace(steps)
      entries = steps.filter_map { |step| trace_entry(step) }
      return if entries.empty?

      Assistant::ChatChannel.broadcast_to(
        Organization.current,
        reply: {role: "assistant", content: {status: :ephemeral, steps: entries}}
      )
    end

    def trace_entry(step)
      case step
      when ReAct::Domain::Steps::Thought
        {type: :thought, text: step.text}
      # NOTE: excluded
      # when ReAct::Domain::Steps::Action
      #   {type: :action, tool: step.tool_name, arguments: step.arguments}
      # when ReAct::Domain::Steps::Observation
      #   {type: :observation, content: step.content, success: step.success}
      end
    end

    # The turn is over: always stop the "thinking…" indicator ChatChannel#ask
    # turned on. A completed run delivers its final answer; a suspension
    # (confirm/ask) delivers its prompt + options; every other outcome just
    # clears the lingering ephemeral trace. Non-ephemeral replies clear the
    # trace on their own; the explicit clear_trace covers the no-reply cases.
    def broadcast_outcome(chat, envelope)
      reply = outcome_reply(chat, envelope)
      if reply
        Assistant::ChatChannel.broadcast_to(Organization.current, thinking: false, reply:)
      else
        Assistant::ChatChannel.broadcast_to(Organization.current, thinking: false, clear_trace: true)
      end
    end

    def outcome_reply(chat, envelope)
      case envelope[:status]
      when :completed
        final_reply_for(chat, envelope) if envelope[:message].present?
      when *SUSPENSION_STATUSES
        suspension_reply_for(chat, envelope)
      when :failed
        failure_reply_for(chat)
      end
    end

    # The engine writes no message on abort (a Failure is a state
    # transition, not a chat turn) — this host persists the user-facing one,
    # same durability guarantee final_reply_for/suspension_reply_for get from
    # messages the engine already wrote.
    def failure_reply_for(chat)
      message = chat.messages.create!(role: "assistant", content: FAILURE_REPLY)
      {
        id: message.id,
        role: "assistant",
        content: {status: "failure"},
        text: FAILURE_REPLY,
        time: (message.created_at.to_f * 1000).to_i
      }
    end

    def final_reply_for(chat, envelope)
      message = final_answer_message(chat)
      extras  = reply_extras(chat)
      persist_reply_extras!(message, extras) if message
      {
        id: message&.id,
        role: "assistant",
        content: extras,
        text: envelope[:message],
        time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
      }
    end

    # Additive display data attached to a completion reply: analytics charts
    # for the turn (if any), the account's still-open task list, and the
    # one-shot reminder. compact_blank drops whichever are empty so `content`
    # stays minimal (a bare prose turn keeps content: {}).
    def reply_extras(chat)
      {
        charts: charts_for(chat),
        tasks: open_tasks_payload(chat.account),
        reminder: reminder_for(chat.account)
      }.compact_blank
    end

    # Durable copy for Assistant::Message#message_record (the page-reload/
    # history-scroll read path — a different AR class over this SAME
    # assistant_messages row) to pick up. The reply extras (charts, the open
    # task list, the reminder) are otherwise computed fresh for this live
    # broadcast only and never touch the row, so a reload/history fetch would
    # show the plain prose reply with none of them — the pinned task card
    # would vanish. Additive keys only, never overwrites — a root reply's
    # content_raw is nil today (AssistantAgent has no output_schema), but stay
    # defensive.
    def persist_reply_extras!(message, extras)
      return if extras.blank?

      message.update_column(:content_raw, (message.content_raw || {}).merge(extras.stringify_keys))
    end

    # Chart data for the analytics delegation(s) this root turn made, if any —
    # see docs/superpowers/specs/2026-07-11-react-analytics-agent-charts-design.md.
    # Never raises: a chart build failure must never block the text reply.
    def charts_for(chat)
      directives = analytics_chats_this_turn(chat.root).flat_map do |analytics_chat|
        trajectory = Container[:projection].from(analytics_chat)
        calls      = trajectory.steps.select { |s| s.is_a?(Domain::Steps::Action) && s.tool_name == "analyze" }
        hint       = trajectory.final_answer&.data&.dig("chart_hint")
        ChartDeriver.call(tool_calls: calls.map(&:arguments), hint:)
      end
      ChartBuilder.call(directives:)
    rescue => e
      Rails.logger.warn("[ReAct::ChatJob] chart build failure — #{e.class}: #{e.message}")
      []
    end

    # Delegation tool_calls named "analytics", made on the root THIS turn, resolved
    # to their spawned/reused child chat via spawning_tool_call_id — the same
    # lookup AgentTool#find_or_spawn itself uses (infrastructure/tools/agent_tool.rb),
    # so it's correct even across a redelegation within one turn: a reused chat's
    # FK is overwritten to point at the LATEST delegating tool_call, so an earlier
    # tool_call from the same turn resolves to nil here and is dropped.
    def analytics_chats_this_turn(root_chat)
      boundary_id = root_chat.messages.by(:user).untagged.order(:created_at, :id).last&.id || 0
      ToolCall
        .joins(:message)
        .where(name: AnalyticsAgent.agent_name)
        .where(assistant_messages: {assistant_chat_id: root_chat.id, id: boundary_id..})
        .filter_map { |tool_call| Chat.find_by(spawning_tool_call_id: tool_call.id) }
    end

    def final_answer_message(chat)
      chat.root.messages.by(:assistant).untagged.order(:created_at, :id).last
    end

    def suspension_reply_for(chat, envelope)
      message = suspension_message(chat)
      {
        id: message&.id,
        role: "assistant",
        content: {options: ui_options(envelope)},
        text: envelope[:message],
        time: ((message&.created_at || Time.zone.now).to_f * 1000).to_i
      }
    end

    def ui_options(envelope)
      case envelope[:status]
      when :awaiting_confirmation then CONFIRM_OPTIONS
      when :awaiting_input then Array(envelope[:options])
      else []
      end
    end

    def suspension_message(chat)
      chat.root.messages.by(:assistant).where(kind: "confirmation").order(:created_at, :id).last
    end

    # One-shot nudge appended to a completion reply when other tasks are still
    # parked, so staff aren't left to remember them unprompted.
    def reminder_for(account)
      parked = ReAct::Task.for_account(account).where(status: :parked).order(:updated_at, :id)
      return nil if parked.empty?

      noun = parked.size == 1 ? "a task" : "#{parked.size} tasks"
      "You still have #{noun} waiting: #{parked.map(&:label).to_sentence}. Reply “resume” to pick it up."
    end

    # ReAct::TaskScheduler#route only sees ReAct::Task rows — an engaged root
    # chat predating this scheduler (or from anything that bypassed it) has
    # none, so #route would abandon it in favor of a brand-new task every
    # turn. Adopt it into the Task table the first time its account's next
    # message arrives, using the same read-only lookup the old single-chat
    # resume_or_spawn relied on (ReAct.find_chat) — a one-time migration cost
    # paid inline instead of a separate backfill script. A no-op once the
    # chat already has a task (the normal case going forward).
    # create_or_find_by! (paired with the unique index on root_chat_id) makes
    # this race-safe: two concurrent jobs adopting the same not-yet-tracked
    # chat can't both win and create a duplicate Task for it.
    def backfill_legacy_task(account)
      chat = ReAct::AssistantAgent.find_chat(account:)
      return if chat.nil?

      ReAct::Task.create_or_find_by!(root_chat_id: chat.id) do |task|
        task.account_id = account.id
        task.status     = :active
        task.label      = chat.goal
      end
    end

    def set_sentry_context(chat, message)
      account = chat.account
      Sentry.set_tags(
        chat_id: chat.id,
        account_id: account&.hashid,
        organization: account&.current_tenant&.tenant_name,
        message: message
      )
      Sentry.set_user(id: account.id) if account.present?
    end

    # The hold-to-confirm gesture sends "yes"; the engine (ApplyDecision) approves
    # only on the canonical "approve". Translate an affirmative reply to "approve"
    # while a confirmation is pending; everything else passes through (the
    # engine denies and keeps the text as the reason). awaiting_input answers are
    # free text and are never rewritten.
    def normalize_decision(chat, message)
      return message unless pending_confirmation?(chat.root)

      affirmative?(message) ? ReAct::Application::ApplyDecision::APPROVE : message
    end

    # A confirm gate parks either the root itself (awaiting_confirmation) or —
    # when the pending tool is a delegation — a descendant, leaving the root
    # blocked. The envelope surfaces the descendant's status either way
    # (RunAgent#blocked_outcome), so the UI shows Approve/Deny for both; the
    # rewrite must fire for both. Mirrors RunAgent#pending_descendant.
    def pending_confirmation?(root)
      case root.status
      when "awaiting_confirmation" then true
      when "blocked" then pending_descendant_status(root) == "awaiting_confirmation"
      else false
      end
    end

    def pending_descendant_status(root)
      pending = root.tree.find do |candidate|
        ReAct::Application::RunAgent::PENDING_STATUSES.include?(candidate.status.to_s)
      end
      pending&.status.to_s
    end

    def affirmative?(message)
      AFFIRMATIVE.match?(message.to_s.strip)
    end

    def extract_message(data)
      return data if data.is_a?(String)
      return data[:message] || data["message"] if data.is_a?(Hash)

      data.to_s
    end
  end
end
