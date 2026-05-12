# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::Planner do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat)     { Assistant::ChatAI.find_or_create_by!(account: account, assistant_ai_model: ai_model) }

  let!(:provider) { create(:provider_profile, name: "John Santos") }
  let!(:service)  { create(:catalog_service, name: "Haircut", price: Money.new(250_00)) }
  let!(:juan)     { create(:customer_record, name: "Juan Dela Cruz") }
  let!(:maria)    { create(:customer_record, name: "Maria Santos") }

  describe "#plan" do
    let(:tasks) do
      [
        { agent: :queue_customer,  params: { customer_name: "Juan",  provider_name: "John" } },
        { agent: :walk_in_session, params: { customer_name: "Maria", service_names: ["haircut"], provider_name: "John" } }
      ]
    end

    before do
      allow(Assistant::AI::PlannerDecomposer).to receive(:decompose).and_return(tasks)
    end

    it "stores the plan in ai_session with awaiting_confirm = true" do
      described_class.new(chat).plan("queue Juan and start Maria's session with John",
                                      %i[queue_customer walk_in_session])

      plan = chat.reload.ai_session["active_plan"]
      expect(plan).to be_present
      expect(plan["awaiting_confirm"]).to eq(true)
      expect(plan["tasks"].size).to eq(2)
      expect(plan["current"]).to eq(0)
    end

    it "broadcasts a plan summary message" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant)
        .with(chat, /task|queue customer|walk.in.session/i)
      described_class.new(chat).plan("anything", %i[queue_customer walk_in_session])
    end

    it "broadcasts a 'couldn't break this down' message and clears state when decomposition yields empty" do
      allow(Assistant::AI::PlannerDecomposer).to receive(:decompose).and_return([])

      expect(Assistant::AI::Broadcaster).to receive(:assistant)
        .with(chat, /couldn't break|one at a time/i)
      described_class.new(chat).plan("anything", %i[queue_customer walk_in_session])

      expect(chat.reload.ai_session).to eq({})
    end
  end

  describe "#resume — confirmation gate" do
    let(:plan_state) do
      {
        "tasks" => [{ "agent" => "queue_customer", "params" => { "customer_name" => "Juan", "provider_name" => "John" } }],
        "current" => 0,
        "results" => [],
        "awaiting_confirm" => true
      }
    end

    before do
      chat.update!(ai_session: { "active_plan" => plan_state })
    end

    it "cancels the plan on 'no' and clears active_plan" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, /cancel/i)
      described_class.new(chat).resume("no")
      expect(chat.reload.ai_session).to eq({})
    end

    it "auto-confirms confirm-requiring agents during plan execution" do
      # With Task 3's fast-path, the plan-level 'yes' auto-confirms each task's
      # internal confirmation, so the per-task confirmation does NOT appear.
      # Instead, QueueCustomerAgent executes its action.
      expect {
        described_class.new(chat).resume("yes")
      }.to change(Calendar::Event, :count).by(1)

      expect(chat.reload.ai_session).to eq({})
    end
  end

  describe "#resume — mid-task NeedsClarification" do
    let!(:juan_reyes) { create(:customer_record, name: "Juan Reyes") }
    let(:plan_state) do
      {
        "tasks" => [
          { "agent" => "queue_customer", "params" => { "customer_name" => "Juan", "provider_name" => "John" } }
        ],
        "current" => 0,
        "results" => [],
        "awaiting_confirm" => false
      }
    end

    before do
      chat.update!(ai_session: { "active_plan" => plan_state })
    end

    it "pauses the plan and broadcasts the clarification reply" do
      expect(Assistant::AI::Broadcaster).to receive(:assistant).with(chat, /which one|multiple/i)
      described_class.new(chat).resume("yes")

      active_plan = chat.reload.ai_session["active_plan"]
      expect(active_plan["active_agent"]).to eq("queue_customer")
      expect(active_plan["agent_state"]).to be_present
    end
  end
end
