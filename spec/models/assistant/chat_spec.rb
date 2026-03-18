# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Chat, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { described_class.create!(assistant_ai_model: ai_model, account: account) }

  def create_message(role:, content: "msg", chat_record: chat)
    chat_record.assistant_messages.create!(role: role, content: content)
  end

  def create_messages(roles, chat_record: chat)
    roles.each { |role| create_message(role: role, chat_record: chat_record) }
  end

  describe "#order_messages_for_llm (private)" do
    subject(:ordered) { chat.send(:order_messages_for_llm, chat.assistant_messages.to_a) }

    context "when messages are within CONTEXT_WINDOW" do
      before do
        create_message(role: :system, content: "instructions")
        create_messages(%i[user assistant user assistant])
      end

      it "returns all messages" do
        expect(ordered.size).to eq(5)
      end

      it "places system messages first" do
        expect(ordered.first.role.to_s).to eq("system")
      end
    end

    context "when messages exceed CONTEXT_WINDOW" do
      before do
        create_message(role: :system, content: "instructions")
        stub_const("Assistant::Chat::CONTEXT_WINDOW", 4)
        # 6 non-system messages: user, assistant, user, assistant, user, assistant
        create_messages(%i[user assistant user assistant user assistant])
      end

      it "keeps system messages" do
        system_msgs = ordered.select { |m| m.role.to_s == "system" }
        expect(system_msgs.size).to eq(1)
        expect(system_msgs.first.content).to eq("instructions")
      end

      it "limits non-system messages to CONTEXT_WINDOW" do
        non_system = ordered.reject { |m| m.role.to_s == "system" }
        expect(non_system.size).to be <= 4
      end

      it "keeps the most recent messages" do
        recent = ordered.reject { |m| m.role.to_s == "system" }
        expect(recent.last).to eq(chat.assistant_messages.where.not(role: :system).order(:id).last)
      end
    end

    context "when app role messages exist" do
      before do
        create_message(role: :system, content: "instructions")
        create_messages(%i[user assistant])
        create_message(role: :app, content: "app context")
        create_messages(%i[user assistant])
      end

      it "excludes app messages from the result" do
        roles = ordered.map { |m| m.role.to_s }
        expect(roles).not_to include("app")
      end
    end

    context "when a summary message exists" do
      before do
        create_message(role: :system, content: "instructions")
        create_message(role: :summary, content: "Previous conversation about customer C-ABC")
        create_messages(%i[user assistant])
      end

      it "injects the summary as a system message" do
        system_msgs = ordered.select { |m| m.role.to_s == "system" }
        expect(system_msgs.size).to eq(2)
      end

      it "prefixes the summary with [Prior conversation summary]" do
        summary_msg = ordered.find { |m| m.content&.include?("Prior conversation summary") }
        expect(summary_msg).to be_present
        expect(summary_msg.content).to include("customer C-ABC")
      end

      it "excludes the original summary message from non-system results" do
        roles = ordered.map { |m| m.role.to_s }
        expect(roles).not_to include("summary")
      end
    end

    context "when cut point falls on a tool result message" do
      before do
        stub_const("Assistant::Chat::CONTEXT_WINDOW", 3)
        # user, assistant (tool_call), tool (result), user, assistant
        create_messages(%i[user assistant tool user assistant])
      end

      it "advances to the next user message boundary" do
        first_non_system = ordered.first
        expect(first_non_system.role.to_s).to eq("user")
      end
    end
  end

  describe "#apply_context_limit (private)" do
    subject(:limited) { chat.send(:apply_context_limit, messages) }

    context "when messages are within the window" do
      let(:messages) do
        create_messages(%i[user assistant user assistant])
        chat.assistant_messages.where.not(role: :system).order(:id).to_a
      end

      it "returns all messages unchanged" do
        expect(limited.size).to eq(4)
      end
    end

    context "when messages exceed the window" do
      before { stub_const("Assistant::Chat::CONTEXT_WINDOW", 4) }

      let(:messages) do
        create_messages(%i[user assistant user assistant user assistant user assistant])
        chat.assistant_messages.where.not(role: :system).order(:id).to_a
      end

      it "returns the last CONTEXT_WINDOW messages" do
        expect(limited).to eq(messages.last(4))
      end
    end
  end

  describe "#find_context_boundary (private)" do
    subject(:boundary) { chat.send(:find_context_boundary, messages) }

    context "when cut point lands on a user message" do
      let(:messages) do
        stub_const("Assistant::Chat::CONTEXT_WINDOW", 2)
        create_messages(%i[user assistant user assistant])
        chat.assistant_messages.where.not(role: :system).order(:id).to_a
      end

      it "returns that index" do
        stub_const("Assistant::Chat::CONTEXT_WINDOW", 2)
        expect(boundary).to eq(2)
      end
    end

    context "when cut point lands on a non-user message" do
      let(:messages) do
        stub_const("Assistant::Chat::CONTEXT_WINDOW", 3)
        # assistant at index 1 is the cut point (5 - 3 = 2, but index 1 is assistant)
        create_messages(%i[user assistant tool user assistant])
        chat.assistant_messages.where.not(role: :system).order(:id).to_a
      end

      it "advances to the next user message" do
        stub_const("Assistant::Chat::CONTEXT_WINDOW", 3)
        expect(messages[boundary].role.to_s).to eq("user")
      end
    end
  end

  describe "#compact!" do
    let(:llm_response) do
      instance_double(RubyLLM::Message, content: "Summary: user queued customer C-ABC")
    end
    let(:llm_chat) { instance_double(RubyLLM::Chat, ask: llm_response) }

    before do
      allow(RubyLLM).to receive(:chat).and_return(llm_chat)
      stub_const("Assistant::Chat::CONTEXT_WINDOW", 4)
    end

    context "when messages are within the window" do
      before { create_messages(%i[user assistant user assistant]) }

      it "does not create a summary" do
        expect { chat.compact! }.not_to change { chat.assistant_messages.where(role: :summary).count }
      end
    end

    context "when messages exceed the window" do
      before { create_messages(%i[user assistant user assistant user assistant user assistant]) }

      it "creates a summary message" do
        expect { chat.compact! }.to change { chat.assistant_messages.where(role: :summary).count }.by(1)
      end

      it "stores the LLM-generated summary" do
        chat.compact!
        summary = chat.assistant_messages.where(role: :summary).last
        expect(summary.content).to eq("Summary: user queued customer C-ABC")
      end

      it "calls RubyLLM with the compact model" do
        chat.compact!
        expect(RubyLLM).to have_received(:chat).with(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
      end
    end

    context "when a previous summary exists" do
      before do
        create_messages(%i[user assistant user assistant user assistant user assistant])
        create_message(role: :summary, content: "Old summary")
      end

      it "passes the previous summary to the LLM" do
        chat.compact!
        expect(llm_chat).to have_received(:ask).with(a_string_including("Old summary"))
      end
    end
  end

  describe "#compact_needed?" do
    before { stub_const("Assistant::Chat::COMPACT_THRESHOLD", 4) }

    context "when messages are within the threshold" do
      before { create_messages(%i[user assistant user assistant]) }

      it "returns false" do
        expect(chat.compact_needed?).to be false
      end
    end

    context "when messages exceed the threshold" do
      before { create_messages(%i[user assistant user assistant user]) }

      it "returns true" do
        expect(chat.compact_needed?).to be true
      end
    end

    context "when system/app/summary messages push count over threshold" do
      before do
        create_message(role: :system, content: "instructions")
        create_message(role: :app, content: "app data")
        create_message(role: :summary, content: "old summary")
        create_messages(%i[user assistant user assistant])
      end

      it "excludes system/app/summary from the count" do
        expect(chat.compact_needed?).to be false
      end
    end
  end
end
