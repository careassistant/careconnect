# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAI, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_models) do
    [
      Assistant::AIModel.create!(model_id: "mistral-large-latest", provider: "mistral", name: "Mistral Small"),
      Assistant::AIModel.create!(model_id: "mistral-small-latest", provider: "mistral", name: "Mistral Small"),
      Assistant::AIModel.create!(model_id: "mistral-medium-2505", provider: "mistral", name: "Mistral Medium")
    ]
  end
  # let(:chat) { Assistant::ChatAI.create!(assistant_ai_model: ai_models.first, account: account, agent: described_class.name) }
  let(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }

  let(:reapply_env_llm_provider) do
    [
      Assistant::ChatAI,
      Calendar::ChatAgent,
      Customer::ChatAgent,
      Provider::ChatAgent
    ].map(&:apply_env_llm_provider)
  end

  describe ".chat_kwargs", skip: "for mistral check only" do
    it "uses mistral-small-latest model" do
      expect(described_class.chat_kwargs[:model]).to eq("mistral-large-latest")
    end

    it "uses mistral provider" do
      expect(described_class.chat_kwargs[:provider]).to eq(:mistral)
    end

    it "assumes model exists" do
      expect(described_class.chat_kwargs[:assume_model_exists]).to be true
    end
  end

  describe ".schema" do
    it "uses the Response schema" do
      expect(described_class.schema).to eq(Assistant::ChatAI::Response)
    end
  end

  describe described_class::Response do
    subject(:properties) { described_class.properties }

    it "defines status field" do
      expect(properties).to have_key(:status)
    end

    it "defines message field" do
      expect(properties).to have_key(:message)
    end

    it "defines data field" do
      expect(properties).to have_key(:data)
    end

    it "defines data.type field" do
      expect(properties[:data][:properties]).to have_key(:type)
    end

    it "defines data.toon field" do
      expect(properties[:data][:properties]).to have_key(:toon)
    end
  end

  describe ".tools" do
    it "defines a tools block" do
      expect(described_class.tools).to be_a(Proc)
    end
  end

  describe "instructions" do
    it "includes routing rules directive" do
      expect(described_class.instructions).to include("Routing rules")
    end

    it "includes TOON prompt" do
      expect(described_class.instructions).to include("TOON")
    end

    it "includes provider sub-agent reference" do
      expect(described_class.instructions).to include(Provider.t(:term))
    end

    it "includes customer sub-agent reference" do
      expect(described_class.instructions).to include(Customer.t(:term))
    end

    it "includes calendar sub-agent reference" do
      expect(described_class.instructions).to include("Calendar sub-agent")
    end

    it "includes code format references" do
      instructions = described_class.instructions
      expect(instructions).to include(Provider.t(:code))
      expect(instructions).to include(Customer.t(:code))
      expect(instructions).to include(Calendar.t(:queue_id))
    end

    it "includes routing rules" do
      expect(described_class.instructions).to include("Routing rules")
    end

    it "includes multi-step workflow guidance" do
      expect(described_class.instructions).to include("Multi-step workflows")
    end

    it "includes walk-in start session workflow" do
      expect(described_class.instructions).to include("Walk-in start session workflow")
    end
  end

  describe ".find_or_create_by!" do
    let(:llm_chat) { instance_double(RubyLLM::Chat) }

    before do
      allow(RubyLLM).to receive(:chat).and_return(llm_chat)
      allow(llm_chat).to receive_messages(
        with_model: llm_chat,
        with_instructions: llm_chat,
        with_tools: llm_chat,
        with_temperature: llm_chat,
        with_schema: llm_chat,
        with_context: llm_chat,
        reset_messages!: nil,
        on_new_message: llm_chat,
        on_end_message: llm_chat,
        add_message: nil
      )
    end

    it "creates a new chat when none exists" do
      expect do
        described_class.find_or_create_by!(account: account)
      end.to change(Assistant::Chat, :count).by(1)
    end

    it "reuses an existing open chat for the same account" do
      first  = described_class.find_or_create_by!(account: account)
      second = described_class.find_or_create_by!(account: account)
      expect(second.id).to eq(first.id)
    end

    it "creates a new chat when existing one is closed" do
      existing = described_class.find_or_create_by!(account: account)
      existing.status_closed!

      new_chat = described_class.find_or_create_by!(account: account)
      expect(new_chat.id).not_to eq(existing.id)
    end

    it "sets the agent name on the chat" do
      agent_chat = described_class.find_or_create_by!(account: account)
      expect(agent_chat.agent).to eq(described_class.name)
    end

    it "associates the chat with the account" do
      agent_chat = described_class.find_or_create_by!(account: account)
      expect(agent_chat.account).to eq(account)
    end
  end

  # INFO: RERECORD_CASSETTES=1 rspec './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1]'
  context "multi provider conversations", type: :llm_chat, vcr: {match_requests_on: %i[method uri]} do
    it_behaves_like "chat ai conversations"
  end

  # # INFO: RERECORD_CASSETTES=1 rspec './spec/ai_agents/assistant/chat_ai_spec.rb[1:7:1]'
  # context "when conversing with mistral ai", :mistral_ai, type: :llm_chat, vcr: {match_requests_on: %i[method uri]} do
  #   around do |example|
  #     ClimateControl.modify(LLM_PROVIDER: "MISTRAL") do
  #       reapply_env_llm_provider
  #       example.run
  #     end
  #   end
  #
  #   it_behaves_like "chat ai conversations"
  # end

  # # INFO: RERECORD_CASSETTES=1 rspec './spec/ai_agents/assistant/chat_ai_spec.rb[1:8:1]'
  # context "when conversing with deepseek ai", :deepseek, type: :llm_chat, vcr: {match_requests_on: %i[method uri]} do
  #   around do |example|
  #     ClimateControl.modify(LLM_PROVIDER: "DEEPSEEK") do
  #       reapply_env_llm_provider
  #       example.run
  #     end
  #   end
  #
  #   it_behaves_like "chat ai conversations"
  # end

  # # WARNING: as of when this was tested, ruby llm doesn't seem to automatically return
  # # the content as defined in the schema
  # context "when conversing with anthropic ai", :anthropic_ai, skip: "disable anthropic", type: :llm_chat, vcr: {tag: :rerecord, match_requests_on: %i[method uri]} do
  #   it_behaves_like "chat ai conversations"
  # end
end
