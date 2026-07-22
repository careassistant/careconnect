# app/domains/re_act/services/task_scheduler.rb
# frozen_string_literal: true

module ReAct
  # Deterministic host-side scheduler over a staff member's task-chats (Option Y).
  # Each task is an independent AssistantAgent root chat; this picks which one a
  # message belongs to (or spawns a new one) and keeps the ReAct::Task rows in
  # sync. Never calls an LLM — routing is regex fast-paths + the local
  # cross-encoder ResponseGate.
  class TaskScheduler
    Routing = Struct.new(:task, :chat, keyword_init: true)

    IDLE_AFTER = 6.hours

    # Anchored, mirrors ChatJob::AFFIRMATIVE / the new NEGATIVE — a confirmation
    # decision is a response to the focused parked task, no reranker needed.
    AFFIRMATIVE = /\A\s*(yes|y|ok|okay|sure|go|do it|proceed|confirm|sige|oo)\s*[.!]?\s*\z/i
    # Fully-anchored, BARE negatives only — "cancel"/"stop" are excluded because
    # they're request verbs in this domain ("cancel Bob's appointment", "stop by
    # later and book Bob"), not denials. A non-bare negative ("no, she's on
    # leave") falls through to ResponseGate, which still classifies it as a
    # denial-response — deny-with-reason still works, just via the reranker.
    NEGATIVE    = /\A\s*(no|nope|nah|don't|do not|deny|hindi|huwag)\s*[.!]?\s*\z/i

    CONFIRM_LABELS = %w[Approve Deny].freeze

    # Statuses a pending chat carries an unanswered prompt in.
    PENDING_STATUSES = %w[awaiting_confirmation awaiting_input].freeze

    attr_reader :account

    def initialize(account:)
      @account = account
    end

    # → Routing. The caller hands routing.chat + the message to ReAct.run, which
    # applies it as a decision (parked chat) or a fresh turn (idle chat).
    def route(message)
      focused = open_tasks.first

      return spawn_task(message) if focused.nil? || close_if_stale!(focused)

      if parked?(focused.root_chat)
        return Routing.new(task: touch(focused), chat: focused.root_chat) if answers?(message, focused.root_chat)

        return spawn_task(message) # interruption of a parked task → a new parallel task
      end

      Routing.new(task: touch(focused), chat: focused.root_chat) # idle/active focused → continue it
    end

    def record_outcome(task:, envelope:)
      return if envelope[:reason] == :superseded

      case envelope[:status]
      when :completed, :halted, :closed, :failed
        task.update!(status: envelope[:status] == :completed ? :done : :cancelled)
      when :awaiting_confirmation, :awaiting_input
        task.update!(status: :parked, label: envelope[:message].presence || task.label)
      else
        task.update!(status: :active)
      end
    end

    private

    def open_tasks
      Task.for_account(account).open.includes(:root_chat).to_a
    end

    def spawn_task(message)
      Task.transaction do
        chat  = ReAct.spawn(ReAct::AssistantAgent, goal: ChatJob::ASSISTANT_GOAL, account:)
        label = message.to_s.strip.truncate(80).presence || "New task"
        task  = Task.create!(account_id: account.id, root_chat: chat, status: :active, label:)
        Routing.new(task:, chat:)
      end
    end

    def touch(task)
      task.update!(status: :active, updated_at: Time.current)
      task
    end

    def close_if_stale!(task)
      last = task.root_chat.messages.maximum(:created_at) || task.root_chat.created_at
      close_task!(task) if last < IDLE_AFTER.ago
      task.cancelled?
    end

    def close_task!(task)
      Task.transaction do
        task.root_chat.close!
        task.update!(status: :cancelled)
      end
    end

    def parked?(chat)
      chat.status == "awaiting_confirmation" ||
        chat.status == "awaiting_input" ||
        (chat.status == "blocked" && pending_descendant?(chat))
    end

    def pending_descendant?(chat)
      chat.tree.any? { |c| PENDING_STATUSES.include?(c.status) }
    end

    def answers?(message, chat)
      return true if AFFIRMATIVE.match?(message.to_s) || NEGATIVE.match?(message.to_s)

      Infrastructure::ResponseGate.response_to_options?(message, option_labels(chat))
    end

    # A confirmation's options are fixed; an ask carries its own options.
    def option_labels(chat)
      pending = chat.tree.find { |c| PENDING_STATUSES.include?(c.status) } || chat
      return CONFIRM_LABELS unless pending.status == "awaiting_input"

      Array(pending.pending_tool_call&.arguments&.dig("options"))
    end
  end
end
