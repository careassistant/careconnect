# spec/domains/assistant/ai_agents/assistant/planner_tool_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlannerTool do
  let!(:account) { create(:account) }
  let!(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }
  let(:tool) { described_class.new(chat: chat) }
  let(:query) { "Register Maria, queue her with Dr. Reyes, and bill her" }

  let(:fake_steps) do
    [
      {
        "id" => "step_1",
        "domain" => "customer",
        "intent" => "create",
        "query" => "Create Maria",
        "dependencies" => [],
        "status" => "pending",
        "result" => nil,
        "error" => nil
      }
    ]
  end

  let(:fake_plan) do
    Assistant::ExecutionPlan.create!(
      chat: chat, account: account, status: :pending, steps: fake_steps
    )
  end

  before do
    allow(Assistant::PlanBuilder).to receive(:new).and_return(
      instance_double(Assistant::PlanBuilder, call: fake_plan)
    )
    allow(Assistant::PlanExecutorJob).to receive(:perform_later)
  end

  describe "#execute" do
    it "calls PlanBuilder with the query" do
      expect(Assistant::PlanBuilder).to receive(:new)
        .with(chat: chat, user_message: query)
        .and_return(instance_double(Assistant::PlanBuilder, call: fake_plan))
      tool.execute(query: query)
    end

    it "enqueues PlanExecutorJob with the plan id" do
      expect(Assistant::PlanExecutorJob).to receive(:perform_later).with(fake_plan.id)
      tool.execute(query: query)
    end

    it "injects an assistant message confirming the plan" do
      expect { tool.execute(query: query) }
        .to change { chat.reload.assistant_messages.where(role: :assistant).count }.by(1)
    end

    it "returns a halt with status done" do
      result = tool.execute(query: query)
      parsed = JSON.parse(result.content)
      expect(parsed["status"]).to eq("done")
    end

    context "when PlanBuilder raises InvalidPlanError" do
      before do
        builder_double = instance_double(Assistant::PlanBuilder)
        allow(builder_double).to receive(:call).and_raise(
          Assistant::PlanBuilder::InvalidPlanError, "bad domain"
        )
        allow(Assistant::PlanBuilder).to receive(:new).and_return(builder_double)
      end

      it "returns a halt with status unfullfilled" do
        result = tool.execute(query: query)
        parsed = JSON.parse(result.content)
        expect(parsed["status"]).to eq("unfullfilled")
      end
    end
  end
end
