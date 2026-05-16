# frozen_string_literal: true

require "factory_bot"
include FactoryBot::Syntax::Methods # NOTE: Include FactoryBot methods

Organization.last.switch! if Rails.env.development?

Current.account      = Account.first
Current.organization = Organization.current

@chat = Assistant::Chat.find_or_create_by!(account: Account.first)

def chat = @chat
def router = @router ||= Assistant::AI::Router.new(@chat)

def reset_chat
  @chat = Assistant::Chat.find_or_create_by!(account: Account.first)
  @router = nil
end

def send_message(text)
  router.route(text)
  chat.assistant_messages
      .where(role: "assistant")
      .where.not("content LIKE ?", '{"transient_system_messages%')
      .reorder(created_at: :desc)
      .first
end

def chat_all_messages
  chat.assistant_messages.order(:created_at)
end
