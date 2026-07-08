# frozen_string_literal: true

module ReAct
  module Application
    # RunOutcome/Failure → AgentResult (spec §10). The envelope always speaks
    # from the root's perspective; richer suspension messages (pending tool,
    # chain, question) arrive via the optional `pending` context (§3.4).
    class EnvelopeBuilder
      include Dry::Monads[:result]

      Option = Domain::AgentResult::Option

      SUPERSEDED_MESSAGE = "superseded"

      APPROVE_DENY = [
        Option.new(label: "Approve", value: "approve"),
        Option.new(label: "Deny", value: "deny")
      ].freeze

      RESUME_CANCEL = [
        Option.new(label: "Resume", value: "resume"),
        Option.new(label: "Cancel", value: "cancel")
      ].freeze

      SUSPENSION_MESSAGES = {
        awaiting_confirmation: "Awaiting confirmation",
        awaiting_input: "Awaiting user input",
        paused: "Run paused"
      }.freeze

      # ask_user's schema says "at most 4 options", but nothing enforces it at
      # execution time — the args are persisted before the tool runs, and the
      # model does occasionally exceed the cap (a deliberately unpatched prompt
      # gap; see AssistantAgent's tool comment). Enforce at render time instead:
      # hosts get at most 4 choice buttons, and anything truncated stays
      # reachable through free text, which every elicitation prompt allows.
      MAX_INPUT_OPTIONS = 4

      def call(result, chat_id:, final_answer: nil, pending: nil)
        case result
        in Success(Domain::RunOutcome::Completed => outcome)
          build(:completed, final_answer&.text.to_s, chat_id: outcome.chat_id, **(final_answer&.data || {}))
        in Success(Domain::RunOutcome::Suspended => outcome)
          suspended(outcome, pending)
        in Failure[:closed, message]
          build(:closed, message, chat_id:)
        in Failure[:interrupted, SUPERSEDED_MESSAGE]
          build(:halted, SUPERSEDED_MESSAGE, chat_id:, reason: :superseded)
        in Failure[:interrupted, message]
          build(:halted, message, chat_id:)
        in Failure[reason, message]
          build(:failed, message, chat_id:, reason:, details: message)
        end
      end

      private

      def suspended(outcome, pending)
        data                   = {chat_id: outcome.chat_id}
        data[:pending_chat_id] = outcome.pending_chat_id if outcome.pending_chat_id
        data.merge!(pending_data(outcome.reason, pending)) if pending

        build(
          outcome.reason,
          suspension_message(outcome.reason, pending),
          options: suspension_options(outcome.reason, pending),
          **data
        )
      end

      def pending_data(reason, pending)
        case reason
        when :awaiting_confirmation
          {
            chain: pending[:chain],
            pending_tool: pending[:pending_tool],
            pending_args: pending[:pending_args]
          }
        when :awaiting_input
          {chain: pending[:chain], question: pending.dig(:pending_args, "question")}
        else
          {}
        end
      end

      def suspension_message(reason, pending)
        return SUSPENSION_MESSAGES.fetch(reason) unless pending

        case reason
        when :awaiting_confirmation
          pending[:pending_message] || "#{pending[:chain].join(" → ")} wants to run " \
                                       "#{pending[:pending_tool]}(#{pending[:pending_args].to_json})"
        when :awaiting_input
          pending.dig(:pending_args, "question") || SUSPENSION_MESSAGES.fetch(reason)
        else
          SUSPENSION_MESSAGES.fetch(reason)
        end
      end

      def suspension_options(reason, pending)
        case reason
        when :awaiting_confirmation then APPROVE_DENY
        when :awaiting_input then input_options(pending)
        when :paused then RESUME_CANCEL
        else [].freeze
        end
      end

      def input_options(pending)
        labels = pending&.dig(:pending_args, "options") || []
        labels.first(MAX_INPUT_OPTIONS).map { |label| Option.new(label: label.to_s, value: label.to_s) }
      end

      def build(status, message, options: [], **data)
        Domain::AgentResult.new(status:, message: message.to_s, options:, data:)
      end
    end
  end
end
