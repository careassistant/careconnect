# frozen_string_literal: true

module ReAct
  # A tracked staff intent for a conversation — a thin reference to the
  # AssistantAgent root chat that handles it, plus display/lifecycle metadata.
  # Host-authored (ReAct::TaskScheduler), never written by an LLM. The chat is
  # the source of truth; `status` mirrors it for the list view and reminders.
  class Task < ApplicationRecord
    self.table_name = "re_act_tasks"

    enum :status, {active: 0, parked: 1, done: 2, cancelled: 3}, default: :active

    belongs_to :root_chat, class_name: "ReAct::Chat"

    validates :label, presence: true
    validates :account_id, presence: true

    scope :for_account, ->(account) { where(account_id: account.id) }
    scope :open, -> { where(status: %i[active parked]).order(updated_at: :desc, id: :desc) }
    scope :pending_or_parked, -> { where(status: %i[active parked]) }
  end
end
