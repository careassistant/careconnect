# frozen_string_literal: true

require "factory_bot"
include FactoryBot::Syntax::Methods # NOTE: Include FactoryBot methods

Organization.last.switch! if Rails.env.development?

Current.account = Account.first

@chat_agent = Assistant::ChatAI

def response = @response
def content = @content

def reset_chat
  @chat = @chat_agent.create_agent(account: Account.first)
end

def chat_all_messages_and_tool_calls
  chat.all_messages_and_tool_calls
end

def chat!
  @chat&.status_closed!
  @chat = nil
  chat
end

def chat
  @chat ||= @chat_agent.find_or_create_by!(account: Account.first)
end

def ask(message)
  start_at = Time.current
  @response = chat.ask(message)
  seconds = Time.current - start_at
  if @response.content.present?
    @content = JSON.parse(@response.content) rescue @response.content
    puts "\n#{@content['message']}\n"
    puts "> #{@content['status']&.purple} #{seconds}"
  else
    puts "\n#{@response.content}\n#{seconds}"
  end
rescue RubyLLM::Error => e
  e.message
  binding.pry
rescue => e
  e.message
end

def close_all_open_chat
  @chat = nil
  Assistant::Chat.status_open.map(&:status_closed!)
end

def last_message
  chat.assistant_messages.last
end
