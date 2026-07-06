# frozen_string_literal: true

module ReAct
  # A parked tree must not rot (spec §8.4): chats awaiting a human past
  # their policy's confirmation_ttl get a deny-by-timeout — enqueued as a
  # NORMAL resume with the expiry decision, so the tree unwinds through the
  # ordinary deny path and the observation text notes the expiry.
  class ConfirmationTtlSweeperJob < ApplicationJob
    queue_as :cron

    PARKED = %i[awaiting_confirmation awaiting_input].freeze

    def perform
      Organization.find_each do |organization|
        organization.switch { sweep }
      rescue => e
        Rails.logger.error("[ReAct::ConfirmationTtlSweeper] org=#{organization.id} #{e.class}: #{e.message}")
      end
    end

    private

    def sweep
      Chat.where(status: PARKED).find_each do |chat|
        ttl = Container[:registry].agent_config_for(chat).policy.confirmation_ttl
        next if chat.updated_at > ttl.seconds.ago

        AgentRunJob.perform_later(
          chat.root.account_id,
          chat_id: chat.root.id,
          run_at: Time.current.to_f,
          decision: Application::ApplyDecision::EXPIRE
        )
      end
    end
  end
end
