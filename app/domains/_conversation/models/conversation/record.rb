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

    def anonymous?
      owner == channel
    end

    def chat(messages)
      Array(messages).each do |message|
        next if message.blank?

        queued_messages[message] = Time.now.utc.to_f
      end
    end

    def channel_typing_on
      channel&.typing_on(by: self) if channel.respond_to?(:typing_on)
    end

    def channel_typing_off
      channel&.typing_off(by: self) if channel.respond_to?(:typing_off)
    end

    def update_last_message_at(now: Time.zone.now)
      update(last_message_at: now)
    end

    def commit_llm_messages
      threads.persist_llm_messages
    end

    def archive_conversation
      # INFO: this kinda basically works like a debounce
      RecordArchiveJob.set(wait_until: 1.day.from_now).reschedule_or_perform_later(id)
    end
  end
end
