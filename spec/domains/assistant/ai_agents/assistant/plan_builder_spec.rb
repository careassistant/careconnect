# spec/domains/assistant/ai_agents/assistant/plan_builder_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlanBuilder do
  let!(:account) { create(:account) }
  let!(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }
  let(:message) { "Register Maria Santos, queue her with Dr. Reyes, and bill her for the consultation" }

  let(:valid_steps) do
    [
      {
        "id" => "step_1",
        "domain" => "customer",
        "intent" => "create patient",
        "query" => "Create patient Maria Santos",
        "dependencies" => []
      },
      {
        "id" => "step_2",
        "domain" => "calendar",
        "intent" => "queue patient",
        "query" => "Queue C-XXX with Dr. Reyes",
        "dependencies" => ["step_1"]
      },
      {
        "id" => "step_3",
        "domain" => "commerce",
        "intent" => "checkout",
        "query" => "Finalize ORD-2026-0001",
        "dependencies" => []
      }
    ]
  end

  # Stub the LLM call — we test validation logic, not LLM output
  def stub_llm(steps)
    llm_double = instance_double(RubyLLM::Chat)
    allow(RubyLLM).to receive(:chat).and_return(llm_double)
    allow(llm_double).to receive(:with_schema).and_return(llm_double)
    response   = double("response", content: {"steps" => steps}.to_json)
    allow(llm_double).to receive(:ask).and_return(response)
  end

  subject(:builder) { described_class.new(chat: chat, user_message: message) }

  describe "#call" do
    context "with a valid multi-domain plan" do
      before { stub_llm(valid_steps) }

      it "creates an ExecutionPlan with pending status" do
        plan = builder.call
        expect(plan).to be_a(Assistant::ExecutionPlan)
        expect(plan).to be_pending
      end

      it "persists the correct number of steps" do
        plan = builder.call
        expect(plan.steps.size).to eq(3)
      end

      it "adds pending status and nil result/error to each step" do
        plan = builder.call
        plan.steps.each do |s|
          expect(s["status"]).to eq("pending")
          expect(s["result"]).to be_nil
          expect(s["error"]).to be_nil
        end
      end

      it "associates the plan with the given chat and account" do
        plan = builder.call
        expect(plan.chat).to eq(chat)
        expect(plan.account).to eq(account)
      end
    end

    context "with an unknown domain" do
      let(:bad_steps) { [valid_steps[0].merge("domain" => "billing")] }

      before { stub_llm(bad_steps) }

      it "raises InvalidPlanError" do
        expect { builder.call }.to raise_error(
          Assistant::PlanBuilder::InvalidPlanError, /billing/
        )
      end
    end

    context "when a step's intent is out of scope for its domain" do
      let(:out_of_scope_steps) do
        [
          {
            "id" => "step_1",
            "domain" => "provider",
            "intent" => "create provider for Dr. Cruz",
            "query" => "Create provider Dr. Ana Cruz",
            "dependencies" => []
          }
        ]
      end

      before { stub_llm(out_of_scope_steps) }

      it "raises InvalidPlanError citing the domain" do
        expect { builder.call }.to raise_error(
          Assistant::PlanBuilder::InvalidPlanError, /provider/i
        )
      end

      it "raises InvalidPlanError mentioning the out-of-scope intent" do
        expect { builder.call }.to raise_error(
          Assistant::PlanBuilder::InvalidPlanError, /out of scope/i
        )
      end
    end

    context "with an in-scope intent on a search-only domain" do
      let(:in_scope_steps) do
        [
          {
            "id" => "step_1",
            "domain" => "provider",
            "intent" => "find Dr. Cruz",
            "query" => "Find provider named Dr. Cruz",
            "dependencies" => []
          }
        ]
      end

      before { stub_llm(in_scope_steps) }

      it "does not raise" do
        expect { builder.call }.not_to raise_error
      end
    end

    context "when a step depends on a commerce step" do
      let(:violating_steps) do
        [
          {
            "id" => "step_1",
            "domain" => "commerce",
            "intent" => "checkout",
            "query" => "Finalize ORD-2026-0001",
            "dependencies" => []
          },
          {
            "id" => "step_2",
            "domain" => "calendar",
            "intent" => "queue",
            "query" => "Queue patient",
            "dependencies" => ["step_1"]
          }
        ]
      end

      before { stub_llm(violating_steps) }

      it "raises CommerceTerminalViolation" do
        expect { builder.call }.to raise_error(
          Assistant::PlanBuilder::CommerceTerminalViolation
        )
      end
    end
  end
end
