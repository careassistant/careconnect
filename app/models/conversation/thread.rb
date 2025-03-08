# frozen_string_literal: true

module Conversation
  class Thread < ApplicationRecord
    enum status: [
      :draft,
      :sent,
      :received,
      :read,
      :unread,
      :unsent,
      :removed
    ]

    belongs_to :record
  end
end
