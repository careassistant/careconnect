# frozen_string_literal: true

module Conversation
  class Thread < ApplicationRecord
    enum :status, {draft: 0, sent: 1, received: 2, read: 3, unread: 4, unsent: 5, removed: 6}

    belongs_to :record
  end
end
