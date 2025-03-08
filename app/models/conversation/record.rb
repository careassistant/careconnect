# frozen_string_literal: true

module Conversation
  class Record < ApplicationRecord
    enum status: [
      :draft,
      :sent,
      :received,
      :read,
      :unread,
      :unsent,
      :removed
    ]

    belongs_to :channel, polymorphic: true

    belongs_to :author # Contact::Messenger
    belongs_to :recipient # Contact::FacebookPage

    has_many :threads

    default_scope { order(sent_id: :asc) }
  end
end
