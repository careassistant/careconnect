# spec/domains/assistant/ai_agents/assistant/retry_plan_tool_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::RetryPlanTool do
  let!(:account) { create(:account) }
  let!(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let(:steps) do
    [
      {
        "id" => "step_1",
        "domain" => "customer",
        "intent" => "create",
        "query" => "Create Maria",
        "dependencies" => [],
        "status" => "completed",
        "result" => "{}",
        "error" => nil
      },
      {
        "id" => "step_2",
        "domain" => "calendar",
        "intent" => "queue",
        "query" => "Queue C-ABC",
        "dependencies" => ["step_1"],
        "status" => "failed",
        "result" => nil,
        "error" => "timeout"
      }
    ]
  end

  let!(:paused_plan) do
    Assistant::ExecutionPlan.create!(
      chat: chat, account: account, status: :paused, steps: steps
    )
  end

  before { allow(Assistant::PlanExecutorJob).to receive(:perform_later) }

  describe "#execute — retry" do
    it "resets failed steps to pending" do
      tool.execute(query: "retry")
      paused_plan.reload
      expect(paused_plan.step_by_id("step_2")["status"]).to eq("pending")
    end

    it "clears errors on retried steps" do
      tool.execute(query: "retry")
      paused_plan.reload
      expect(paused_plan.step_by_id("step_2")["error"]).to be_nil
    end

    it "enqueues PlanExecutorJob" do
      expect(Assistant::PlanExecutorJob).to receive(:perform_later).with(paused_plan.id)
      tool.execute(query: "retry")
    end

    it "injects a retry confirmation message" do
      expect { tool.execute(query: "retry") }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end

    it "returns a halt with status done" do
      result = tool.execute(query: "retry")
      expect(JSON.parse(result.content)["status"]).to eq("done")
    end
  end

  describe "#execute — cancel" do
    it "marks the plan as failed" do
      tool.execute(query: "cancel")
      expect(paused_plan.reload).to be_failed
    end

    it "does not enqueue a job" do
      expect(Assistant::PlanExecutorJob).not_to receive(:perform_later)
      tool.execute(query: "cancel")
    end

    it "injects a cancellation message" do
      expect { tool.execute(query: "cancel") }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end
  end

  describe "#execute — no paused plan" do
    before { paused_plan.update!(status: :completed) }

    it "injects a not-found message" do
      expect { tool.execute(query: "retry") }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end
  end
end
