# frozen_string_literal: true

module ReAct
  # The unit of execution (spec §8.1, design §4.7) — follows the
  # Assistant::ChatAskJob idiom: account-first tenant resolution, Current
  # attributes, organization.switch. run_at is REQUIRED and stamped
  # Time.current.to_f at ENQUEUE time; retry_on re-executes with the
  # ORIGINAL args, so a retry keeps its fencing token and a newer run
  # supersedes it. Host notification wiring is Phase 5 territory — this job
  # logs the envelope status and stops.
  class AgentRunJob < ApplicationJob
    queue_as :re_act
    retry_on RubyLLM::BadRequestError, wait: :polynomially_longer, attempts: 3

    TERMINAL_STATUSES = %i[completed failed halted closed].freeze

    def perform(account_id, chat_id:, run_at:, decision: nil)
      account              = Account.find(account_id)
      organization         = account.current_tenant
      Current.account      = account
      Current.organization = organization

      organization.switch do
        chat     = Chat.find(chat_id)
        set_sentry_context(chat)
        envelope = instrument_run(chat, run_at, decision)
        Assistant::Broadcaster.push
        clear_fence(chat, envelope)
        Rails.logger.info("[ReAct::AgentRunJob] chat=#{chat.id} status=#{envelope[:status]}")
      end
    end

    private

    # rubocop:disable Naming/AccessorMethodName -- matches Assistant::ChatAskJob idiom
    def set_sentry_context(chat)
      Sentry.set_tags(
        re_act_chat_id: chat.id,
        account_id: chat.account&.hashid,
        organization: Apartment::Tenant.current
      )
      Sentry.set_user(id: chat.account_id) if chat.account_id
    end
    # rubocop:enable Naming/AccessorMethodName

    def instrument_run(chat, run_at, decision)
      ActiveSupport::Notifications.instrument(
        "re_act.run", chat_id: chat.id, agent_name: chat.agent, run_at:, decision:
      ) do |payload|
        envelope          = ReAct.run(chat:, run_at:, message: decision)
        payload[:status]  = envelope[:status]
        envelope
      end
    end

    # The superseded loser writes nothing it no longer owns — including the
    # fence key the successor is running under (spec §8.2 rule 3).
    def clear_fence(chat, envelope)
      return unless TERMINAL_STATUSES.include?(envelope[:status])
      return if envelope[:reason] == :superseded

      Infrastructure::Signals::RedisFenceSignal.clear!(chat.root.id)
    end
  end
end
