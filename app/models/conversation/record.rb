# frozen_string_literal: true

module Conversation
  class Record < ApplicationRecord
    enum :status, {draft: 0, sent: 1, received: 2, read: 3, unread: 4, unsent: 5, removed: 6}

    belongs_to :channel, polymorphic: true

    belongs_to :author # Contact::Messenger
    belongs_to :recipient # Contact::FacebookPage

    has_many :threads
  end
end
