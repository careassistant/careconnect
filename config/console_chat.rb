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

def reload_chat
  @chat = Assistant::Chat.status_open.find_or_create_by!(account: @account)
end

# NOTE: v2 router/send_message helpers removed in Task 2 of the v3 plan.
# v3 will reintroduce a console entry point once the OrchestratorAgent lands.

def all_messages_and_tool_calls(from_last_user_message: true)
  reload_chat
  chat.all_messages_and_tool_calls(from_last_user_message:)
end

=begin
close_all_open_chat
message = "show revenue for the past week"
result1 = ask message
close_all_open_chat
result2 = react_ask message
=end
def ask(message)
  Assistant::Orchestrator.new(chat: chat).call(message: message)
  chat.messages.by(:assistant).last
    .message_record
    .tap { |r| puts [ "\n", r.dig('reply', 'text').to_s.purple, "\n\n" ].join }
end

def desk_ask(message)
  desk = Assistant::DeskAgent.resolve_for(chat)
  desk.ask(message).content
end

def react_ask(message)
  Assistant::ReactAgent.new(chat: chat).call(message: message)
  chat.messages.by(:assistant).last
    .message_record
    .tap { |r| puts [ "\n", r.dig('reply', 'text').to_s.purple, "\n\n" ].join }
end

def close_all_open_chat
  Assistant::Chat.status_open.map(&:status_closed!)
  reset_chat
end

def today_messages
  Current.account
    .messages
    .parent_chat
    .assistant_user_conversations
    .exclude_statuses(%w[ephemeral failure])
    .created(Time.current.beginning_of_day..)
    .limit(100)
    .chronological.map do |m|
      content = JSON.parse(m.send(:extract_content)) rescue m.send(:extract_content)
      [
        m.id,
        m.chat.parent? ? nil : :SUBAGENT,
        m.chat.agent,
        m.role.to_sym,
        content,
        m.tool_calls
         .map { |t| ['tool_call', t.name, t.arguments] }
      ].flatten.select(&:present?)
    end
end
