# frozen_string_literal: true

module ReAct
  module Application
    # RunOutcome/Failure → AgentResult (spec §10). The envelope always speaks
    # from the root's perspective; richer suspension messages (pending tool,
    # chain) arrive with delegation in Phase 4.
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

      def call(result, chat_id:, final_answer: nil)
        case result
        in Success(Domain::RunOutcome::Completed => outcome)
          build(:completed, final_answer.to_s, chat_id: outcome.chat_id)
        in Success(Domain::RunOutcome::Suspended => outcome)
          suspended(outcome)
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

      def suspended(outcome)
        data                   = {chat_id: outcome.chat_id}
        data[:pending_chat_id] = outcome.pending_chat_id if outcome.pending_chat_id

        build(
          outcome.reason,
          SUSPENSION_MESSAGES.fetch(outcome.reason),
          options: options_for(outcome.reason),
          **data
        )
      end

      def options_for(reason)
        case reason
        when :awaiting_confirmation then APPROVE_DENY
        when :paused then RESUME_CANCEL
        else [].freeze
        end
      end

      def build(status, message, options: [], **data)
        Domain::AgentResult.new(status:, message: message.to_s, options:, data:)
      end
    end
  end
end
