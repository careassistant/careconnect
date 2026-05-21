# frozen_string_literal: true

require "factory_bot"
include FactoryBot::Syntax::Methods # NOTE: Include FactoryBot methods

Organization.last.switch! if Rails.env.development?

Current.account      = Account.first
Current.organization = Organization.current

@chat = Assistant::Chat.find_or_create_by!(account: Account.first)

def chat = @chat # rubocop:disable Style/TrivialAccessors

def reset_chat
  @chat = Assistant::Chat.find_or_create_by!(account: Account.first)
end

# NOTE: v2 router/send_message helpers removed in Task 2 of the v3 plan.
# v3 will reintroduce a console entry point once the OrchestratorAgent lands.

def chat_all_messages
  chat.reload.assistant_messages.order(:created_at)
end

def ask(message)
  Assistant::Orchestrator.call(
    chat: chat,
    message: message
  )
end
