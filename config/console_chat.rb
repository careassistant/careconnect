# frozen_string_literal: true

require "factory_bot"
include FactoryBot::Syntax::Methods # NOTE: Include FactoryBot methods

Organization.last.switch! if Rails.env.development?

def response
  @response
end

def reset_chat
  @chat = Assistant::ChatAI.create_agent(account: Account.first)
end

def resume_chat
  @chat = Assistant::ChatAI.find_or_create_by!(account: Account.first)
end

def chat_messages_tool_calls
  messages = chat.all_messages.pluck(:created_at, :content, :content_raw).map(&:compact)
  tool_calls = chat.all_tool_calls.pluck(:created_at, :name, :arguments)
  (messages + tool_calls).sort_by(&:first)
end

def chat!
  @chat&.status_closed!
  @chat = nil
  chat
end

def chat
  @chat ||= Assistant::ChatAI.find_or_create_by!(account: Account.first)
end

def ask(message)
  start_at = Time.current
  @response = chat.ask(message)
  seconds = Time.current - start_at
  if @response.content.present?
    content = JSON.parse(@response.content) rescue @response.content
    puts "\n#{content['message']}\n"
    puts "> #{content['status'].purple} #{seconds}"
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
