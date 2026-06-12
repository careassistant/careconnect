# frozen_string_literal: true

if Rails.env.development?
  require "factory_bot"
  include FactoryBot::Syntax::Methods # NOTE: Include FactoryBot methods
end

Organization.last.switch! if Rails.env.development?

Current.account      = Account.first
Current.organization = Organization.current

@account = Account.first
@chat = Assistant::Chat.status_open.find_or_create_by!(account: @account)

def chat = @chat # rubocop:disable Style/TrivialAccessors

def reset_chat
  @chat.status_closed!
  @chat = Assistant::Chat.status_open.find_or_create_by!(account: Account.first)
end

# NOTE: v2 router/send_message helpers removed in Task 2 of the v3 plan.
# v3 will reintroduce a console entry point once the OrchestratorAgent lands.

def all_messages_and_tool_calls
  chat.reload
  chat.all_messages_and_tool_calls
end

def ask(message)
  Assistant::Orchestrator.new(chat: chat).call(message: message)
  chat.messages.by(:assistant).last
    .message_record
    .tap { |r| puts [ "\n", r.dig('reply', 'text').to_s.purple, "\n\n" ].join }
end

def close_all_open_chat
  Assistant::Chat.status_open.map(&:status_closed!)
  reset_chat
end
