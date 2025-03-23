# frozen_string_literal: true

module Conversation
  class Thread < ApplicationRecord
    include Hashid::Rails

    enum :status, {draft: 0, sent: 1, received: 2, read: 3, unread: 4, unsent: 5, removed: 6}, prefix: true

    belongs_to :author # Contact::Messenger
    belongs_to :recipient # Contact::FacebookPage

    belongs_to :record
  end
end
