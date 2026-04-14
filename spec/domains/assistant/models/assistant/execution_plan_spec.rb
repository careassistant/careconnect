# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ExecutionPlan, type: :model do
  let!(:account) { create(:account) }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account) }

  let(:steps) do
    [
      { "id" => "step_1", "domain" => "customer", "intent" => "create patient",
        "query" => "Create patient Maria", "dependencies" => [], "status" => "pending",
        "result" => nil, "error" => nil },
      { "id" => "step_2", "domain" => "calendar", "intent" => "queue patient",
        "query" => "Queue C-ABC with Dr Reyes", "dependencies" => ["step_1"],
        "status" => "pending", "result" => nil, "error" => nil },
      { "id" => "step_3", "domain" => "commerce", "intent" => "checkout",
        "query" => "Finalize ORD-2026-0001", "dependencies" => [],
        "status" => "pending", "result" => nil, "error" => nil }
    ]
  end

  def create_plan(overrides = {})
    described_class.create!(
      chat: chat, account: account, status: :pending,
      steps: steps, **overrides
    )
  end

  describe "#next_runnable_steps" do
    it "returns steps with no dependencies when all are pending" do
      plan = create_plan
      runnable = plan.next_runnable_steps
      expect(runnable.map { |s| s["id"] }).to contain_exactly("step_1", "step_3")
    end

    it "returns step_2 once step_1 is completed" do
      updated = steps.map do |s|
        s["id"] == "step_1" ? s.merge("status" => "completed") : s
      end
      plan = create_plan(steps: updated)
      runnable = plan.next_runnable_steps
      expect(runnable.map { |s| s["id"] }).to contain_exactly("step_2", "step_3")
    end

    it "returns empty when all pending steps have incomplete dependencies" do
      updated = steps.map { |s| s.merge("status" => "running") }
      plan    = create_plan(steps: updated)
      expect(plan.next_runnable_steps).to be_empty
    end
  end

  describe "#mark_step!" do
    it "updates the target step status" do
      plan = create_plan
      plan.mark_step!("step_1", status: :completed, result: '{"status":"done"}')
      plan.reload
      expect(plan.step_by_id("step_1")["status"]).to eq("completed")
    end

    it "does not mutate other steps" do
      plan = create_plan
      plan.mark_step!("step_1", status: :completed)
      plan.reload
      expect(plan.step_by_id("step_2")["status"]).to eq("pending")
    end

    it "stores result and error" do
      plan = create_plan
      plan.mark_step!("step_1", status: :failed, error: "timeout")
      plan.reload
      expect(plan.step_by_id("step_1")["error"]).to eq("timeout")
    end
  end

  describe "#all_completed?" do
    it "returns false when any step is pending" do
      expect(create_plan).not_to be_all_completed
    end

    it "returns true when all steps are completed or skipped" do
      finished = steps.map { |s| s.merge("status" => "completed") }
      expect(create_plan(steps: finished)).to be_all_completed
    end

    it "returns true when steps are a mix of completed and skipped" do
      mixed = steps.each_with_index.map do |s, i|
        s.merge("status" => i.even? ? "completed" : "skipped")
      end
      expect(create_plan(steps: mixed)).to be_all_completed
    end
  end

  describe "#completed_step_count" do
    it "counts only completed steps" do
      mixed = steps.each_with_index.map do |s, i|
        s.merge("status" => i == 0 ? "completed" : "pending")
      end
      expect(create_plan(steps: mixed).completed_step_count).to eq(1)
    end
  end

  describe "status enum" do
    it "transitions through lifecycle statuses" do
      plan = create_plan
      plan.running!
      expect(plan).to be_running
      plan.paused!
      expect(plan).to be_paused
      plan.completed!
      expect(plan).to be_completed
    end
  end
end
