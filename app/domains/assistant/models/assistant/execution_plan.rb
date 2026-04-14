# frozen_string_literal: true

module Assistant
  class ExecutionPlan < ApplicationRecord
    TERMINAL_STATUSES = %w[completed skipped].freeze

    enum :status, {pending: 0, running: 1, paused: 2, completed: 3, failed: 4}
    belongs_to :chat, class_name: "Assistant::Chat"
    belongs_to :account

    def next_runnable_steps
      completed_ids = steps.select { |s| s["status"] == "completed" }.map { |s| s["id"] }
      steps.select do |s|
        s["status"] == "pending" &&
          s["dependencies"].all? { |dep| completed_ids.include?(dep) }
      end
    end

    def step_by_id(id)
      steps.find { |s| s["id"] == id }
    end

    def mark_step!(id, status:, result: nil, error: nil)
      updated = steps.map do |s|
        next s unless s["id"] == id

        s.merge("status" => status.to_s, "result" => result, "error" => error)
      end
      update!(steps: updated)
    end

    def all_completed?
      steps.all? { |s| TERMINAL_STATUSES.include?(s["status"]) }
    end

    def completed_step_count
      steps.count { |s| s["status"] == "completed" }
    end
  end
end
