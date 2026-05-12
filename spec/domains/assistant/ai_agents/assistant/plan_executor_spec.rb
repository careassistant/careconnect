# spec/domains/assistant/ai_agents/assistant/plan_executor_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlanExecutor do
  let!(:account) { create(:account) }
  let!(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }

  let(:steps) do
    [
      {
        "id" => "step_1",
        "domain" => "customer",
        "intent" => "create patient",
        "query" => "Create patient Maria",
        "dependencies" => [],
        "status" => "pending",
        "result" => nil,
        "error" => nil
      },
      {
        "id" => "step_2",
        "domain" => "calendar",
        "intent" => "queue patient",
        "query" => "Queue C-ABC",
        "dependencies" => ["step_1"],
        "status" => "pending",
        "result" => nil,
        "error" => nil
      }
    ]
  end

  let(:plan) do
    Assistant::ExecutionPlan.create!(
      chat: chat, account: account, status: :pending, steps: steps
    )
  end

  def stub_tool_success(tool_class, message: "done")
    halt     = RubyLLM::Tool::Halt.new({status: "done", message: message}.to_json)
    instance = instance_double(tool_class, execute: halt)
    allow(tool_class).to receive(:new).and_return(instance)
    instance
  end

  def stub_tool_error(tool_class, error: "timeout")
    instance = instance_double(tool_class)
    allow(tool_class).to receive(:new).and_return(instance)
    allow(instance).to receive(:execute).and_raise(StandardError, error)
    instance
  end

  def stub_tool_status(tool_class, status:, message: "stubbed")
    halt     = RubyLLM::Tool::Halt.new({status: status, message: message}.to_json)
    instance = instance_double(tool_class, execute: halt)
    allow(tool_class).to receive(:new).and_return(instance)
    instance
  end

  before do
    allow(Assistant::ChatChannel).to receive(:broadcast_to)
  end

  subject(:executor) { described_class.new(plan) }

  describe "#run — happy path" do
    before do
      stub_tool_success(Customer::SubAgentTool, message: "Patient created")
      stub_tool_success(Calendar::SubAgentTool, message: "Patient queued")
    end

    it "marks the plan as completed" do
      executor.run
      expect(plan.reload).to be_completed
    end

    it "marks all steps as completed" do
      executor.run
      plan.reload.steps.each do |s|
        expect(s["status"]).to eq("completed")
      end
    end

    it "injects a synthesis assistant message" do
      expect { executor.run }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end

    it "broadcasts step_progress for each step" do
      executor.run
      expect(Assistant::ChatChannel).to have_received(:broadcast_to)
        .with(account, hash_including(step_progress: hash_including(step_id: "step_1")))
      expect(Assistant::ChatChannel).to have_received(:broadcast_to)
        .with(account, hash_including(step_progress: hash_including(step_id: "step_2")))
    end
  end

  describe "#run — step failure" do
    before do
      stub_tool_success(Customer::SubAgentTool, message: "Patient created")
      stub_tool_error(Calendar::SubAgentTool, error: "Queue full")
    end

    it "pauses the plan" do
      executor.run
      expect(plan.reload).to be_paused
    end

    it "marks the failed step as failed" do
      executor.run
      expect(plan.reload.step_by_id("step_2")["status"]).to eq("failed")
    end

    it "stores the error on the failed step" do
      executor.run
      expect(plan.reload.step_by_id("step_2")["error"]).to eq("Queue full")
    end

    it "injects a pause message with retry instructions" do
      expect { executor.run }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
      message = chat.reload.assistant_messages.where(role: :assistant).last.content
      expect(message).to include("retry")
    end
  end

  describe "#run — sub-agent returns 'unfulfilled' status" do
    before do
      stub_tool_status(Customer::SubAgentTool, status: "unfulfilled", message: "no match")
    end

    it "pauses the plan instead of advancing" do
      executor.run
      expect(plan.reload).to be_paused
    end

    it "marks the unfulfilled step as :failed (not :completed)" do
      executor.run
      expect(plan.reload.step_by_id("step_1")["status"]).to eq("failed")
    end

    it "does NOT advance to the next step" do
      executor.run
      expect(plan.reload.step_by_id("step_2")["status"]).to eq("pending")
    end

    it "injects a pause message" do
      expect { executor.run }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end
  end

  describe "#run — sub-agent returns non-terminal status (need feedback)" do
    before do
      stub_tool_status(Customer::SubAgentTool, status: "need feedback", message: "which Maria?")
    end

    it "pauses the plan" do
      executor.run
      expect(plan.reload).to be_paused
    end

    it "marks the step as :paused (not :completed, not :failed)" do
      executor.run
      expect(plan.reload.step_by_id("step_1")["status"]).to eq("paused")
    end

    it "does NOT advance to the next step" do
      executor.run
      expect(plan.reload.step_by_id("step_2")["status"]).to eq("pending")
    end

    it "stores the sub-agent message on the step result" do
      executor.run
      result_json = plan.reload.step_by_id("step_1")["result"]
      expect(JSON.parse(result_json)["status"]).to eq("need feedback")
    end
  end

  describe "#run — tenant guard" do
    # The account needs an organization so guard_tenant! has a tenant_name to compare.
    before { create(:affiliation, account: account) }

    it "raises when tenant does not match account's organization" do
      allow(Apartment::Tenant).to receive(:current).and_return("wrong_tenant")
      expect { executor.run }.to raise_error(/[Tt]enant mismatch/)
    end
  end
end
