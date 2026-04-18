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
    halt     = RubyLLM::Tool::Halt.new(content: {status: "done", message: message}.to_json)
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

  describe "#run — tenant guard" do
    # The account needs an organization so guard_tenant! has a tenant_name to compare.
    before { create(:affiliation, account: account) }

    it "raises when tenant does not match account's organization" do
      allow(Apartment::Tenant).to receive(:current).and_return("wrong_tenant")
      expect { executor.run }.to raise_error(/[Tt]enant mismatch/)
    end
  end
end
