# frozen_string_literal: true

module Conversation
  class Record < ApplicationRecord
    include Hashid::Rails
    include Redis::Objects
    TIMEOUT_IN_SECONDS = 60.seconds.to_i
    LLM_MESSAGE_LIMIT  = 50

    enum :status, {active: 0, archived: 1, failure: 2}, prefix: true
    events(Publisher.new)

    redis_id_field :redis_id_field
    sorted_set :queued_messages, expiration: 5.days.to_i
    sorted_set :llm_messages, expiration: 5.days.to_i
    sorted_set :failed_messages, expiration: 3.days.to_i

    # NOTE: user or Contact::Messenger
    belongs_to :owner, polymorphic: true

    # NOTE: Contact::Messenger
    belongs_to :channel, polymorphic: true, optional: true, inverse_of: :conversations

    # NOTE: Contact::FacebookPage if blank its MessengerAssistant::FacebookPage
    belongs_to :recipient, polymorphic: true, optional: true

    has_many :threads, dependent: :destroy do
      def persist_llm_messages
        owner = proxy_association.owner
        commit_llm_messages(owner)
      end
    end

    after_initialize :llm_message_rehydrate, if: :persisted?
    after_commit :commit_llm_messages, if: :status_archived?
    after_commit :switch_agent_state, if: :saved_change_to_state?
    after_commit :archive_conversation, if: :status_active?

    scope :latest, -> { where(last_message_at: 1.day.ago..) }

    def redis_id_field
      [
        Apartment::Tenant.current,
        "Conversation",
        hashid
      ].join(":")
    end

    def recipient
      super || MessengerAssistant::FacebookPage.new(conversation: self)
    end

    def assistant
      @assistant ||= agent.assistant.tap do |assistant|
        assistant.add_message_callback = method(:assistant_add_llm_messages)
      end
    end

    def assistant_add_llm_messages(message)
      llm_messages[
        {
          at: Time.zone.now.iso8601,
          yaml: YAML.dump(message)
        }.to_json
      ] = Time.now.utc.to_f
    end

    def agent
      @agent ||= agent_by_state
    end

    def agent_by_state
      return Account::SignUpAgent.new(conversation: self) if anonymous?

      case state
      when "professional_management"
        Provider::AdministrationAgent.new(conversation: self)
      else
        Provider::OperationAgent.new(conversation: self)
      end
    end

    def anonymous?
      owner == channel
    end

    def chat(messages)
      Array(messages).each do |message|
        next if message.blank?

        queued_messages[message] = Time.now.utc.to_f
      end
    end

    def chat!(...)
      chat(...)
      read_enqueued_messages
      complete!
      last_assistant_message
    end

    def last_assistant_message
      last_message_by(role: "assistant")&.content
    end

    def last_message_by(role: "assistant")
      index = assistant.messages.rindex { |m| m.role == role }
      assistant.messages[index] if index
    end

    def send_reply_to_channel
      channel_typing_on
      if complete!
        channel.reply(last_assistant_message, by: self)
        events.publish("replied_to_channel", channel: channel, message: last_assistant_message)
      end
      channel_typing_off
    end

    def channel_typing_on
      channel&.typing_on(by: self) if channel.respond_to?(:typing_on)
    end

    def channel_typing_off
      channel&.typing_off(by: self) if channel.respond_to?(:typing_off)
    end

    def read_enqueued_messages
      return false unless queued_messages.any?

      count = queued_messages.count
      key   = queued_messages.key

      channel&.mark_seen(by: self) if channel.respond_to?(:mark_seen)

      messages_with_scores = queued_messages.redis.zpopmin(key, count)
      return false if messages_with_scores.nil?

      messages_with_scores = [messages_with_scores] if count == 1

      messages_with_scores.each do |content, _score|
        assistant.add_message(content: content)
      end

      messages_with_scores
    end

    # NOTE:
    # Faraday::TooManyRequestsError gets raise if there is throlling limit
    # Timeout::Error raised if it maxed out on waiing for response
    def complete!
      return unless status_active?

      assistant.run!
      Timeout.timeout(TIMEOUT_IN_SECONDS) do
        sleep 0.25 until assistant.state == :completed
      end
      true
    # WARN: bad request, issues with assistant.messages
    rescue Timeout::Error, Faraday::BadRequestError
      channel_typing_off
      status_failure!
      false
    end

    def llm_message_histories
      return [] unless llm_messages.any?

      message_class     = assistant.messages.first.class
      expire_tool_calls = []
      llm_messages.max(LLM_MESSAGE_LIMIT).reverse.filter_map do |json|
        hash = JSON.parse(json).with_indifferent_access

        next unless (at = hash[:at]) && (yaml = hash[:yaml])

        timestamp     = Time.zone.parse(at)
        message       = YAML.load(yaml, permitted_classes: [message_class])
        tool_call_ids = message.tool_calls.map { |h| h["id"] }

        if message.role == "assistant" && tool_call_ids.any? && timestamp <= 1.hour.ago
          expire_tool_calls.concat(tool_call_ids)
          nil
        elsif expire_tool_call_result?(message, expire_tool_calls: expire_tool_calls)
          nil
        elsif timestamp >= 1.hour.ago
          message
        end
      end
    end

    def expire_tool_call_result?(message, expire_tool_calls: [])
      message.role == "tool" && message.tool_call_id.present? && expire_tool_calls.include?(message.tool_call_id)
    end

    def llm_message_rehydrate
      assistant.messages.concat(llm_message_histories) if assistant.messages.one?
    end

    def commit_llm_messages
      threads.persist_llm_messages
    end

    def update_last_message_at(now: Time.zone.now)
      update(last_message_at: now)
    end

    def switch_agent_state
      commit_llm_messages
      llm_messages.clear
      @agent     = nil
      @assistant = nil
      llm_message_rehydrate
    end

    def archive_conversation
      # INFO: this kinda basically works like a debounce
      RecordArchiveJob.set(wait_until: 1.day.from_now).reschedule_or_perform_later(id)
    end
  end
end
