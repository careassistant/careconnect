# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Chat, type: :model do
  subject(:chat_instance) { described_class.new }

  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { described_class.create!(ai_model: ai_model, account: account) }

  def create_message(role:, content: "msg", chat_record: chat)
    chat_record.messages.create!(role: role, content: content)
  end

  def create_messages(roles, chat_record: chat)
    roles.each { |role| create_message(role: role, chat_record: chat_record) }
  end

  it { is_expected.to belong_to(:account).optional }
  it { is_expected.to belong_to(:parent).class_name("Assistant::Chat").optional }
  it { is_expected.to have_many(:children).class_name("Assistant::Chat") }

  it do
    is_expected.to define_enum_for(:status)
      .with_values(
        open: 0,
        active: 1,
        closed: 2,
        error: 3,
        pending: 4,
        running: 5,
        blocked: 6,
        awaiting_confirmation: 7,
        awaiting_input: 8,
        paused: 9,
        completed: 10,
        failed: 11,
        halted: 12
      )
      .with_prefix(:status)
      .backed_by_column_of_type(:integer)
  end

  describe "#order_messages_for_llm (private)" do
    subject(:ordered) { chat.send(:order_messages_for_llm, chat.messages.to_a) }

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
        expect(recent.last).to eq(chat.messages.where.not(role: :system).order(:id).last)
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
        chat.messages.where.not(role: :system).order(:id).to_a
      end

      it "returns all messages unchanged" do
        expect(limited.size).to eq(4)
      end
    end

    context "when messages exceed the window" do
      before { stub_const("Assistant::Chat::CONTEXT_WINDOW", 4) }

      let(:messages) do
        create_messages(%i[user assistant user assistant user assistant user assistant])
        chat.messages.where.not(role: :system).order(:id).to_a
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
        chat.messages.where.not(role: :system).order(:id).to_a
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
        chat.messages.where.not(role: :system).order(:id).to_a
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
        expect { chat.compact! }.not_to change { chat.messages.where(role: :summary).count }
      end
    end

    context "when messages exceed the window" do
      before { create_messages(%i[user assistant user assistant user assistant user assistant]) }

      it "creates a summary message" do
        expect { chat.compact! }.to change { chat.messages.where(role: :summary).count }.by(1)
      end

      it "stores the LLM-generated summary" do
        chat.compact!
        summary = chat.messages.where(role: :summary).last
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

  describe "#parent?" do
    context "when the chat has no parent (root chat)" do
      it "returns true" do
        expect(chat.parent?).to be true
      end
    end

    context "when the chat has a parent" do
      let(:child_chat) { described_class.create!(ai_model: ai_model, account: account, parent: chat) }

      it "returns false" do
        expect(child_chat.parent?).to be false
      end
    end
  end

  describe "#idle_chat?" do
    context "when there are no assistant messages" do
      before { create_message(role: :user, content: "hello") }

      it "returns true" do
        expect(chat.idle_chat?).to be true
      end
    end

    context "when the last assistant message is older than the since: threshold" do
      before do
        travel_to(25.hours.ago) { create_message(role: :assistant, content: "old reply") }
      end

      it "returns true" do
        expect(chat.idle_chat?).to be true
      end
    end

    context "when the last assistant message is newer than the since: threshold" do
      before { create_message(role: :assistant, content: "recent reply") }

      it "returns false" do
        expect(chat.idle_chat?).to be false
      end
    end

    context "when using the default 24-hour threshold" do
      before do
        travel_to(23.hours.ago) { create_message(role: :assistant, content: "recent-ish reply") }
      end

      it "returns false for a message within 24 hours" do
        expect(chat.idle_chat?).to be false
      end
    end

    context "with an explicit since: argument" do
      before do
        travel_to(2.hours.ago) { create_message(role: :assistant, content: "reply 2 hours ago") }
      end

      it "returns true when the message is older than the custom threshold" do
        expect(chat.idle_chat?(since: 1.hour.ago)).to be true
      end

      it "returns false when the message is newer than the custom threshold" do
        expect(chat.idle_chat?(since: 3.hours.ago)).to be false
      end
    end
  end

  describe "#last_user_message" do
    context "when there are no user messages" do
      before { create_message(role: :assistant, content: "hi") }

      it "returns nil" do
        expect(chat.last_user_message).to be_nil
      end
    end

    context "when user messages exist" do
      before do
        create_message(role: :user, content: "first")
        create_message(role: :assistant, content: "reply")
        create_message(role: :user, content: "second")
      end

      it "returns the most recent user message" do
        expect(chat.last_user_message.content).to eq("second")
      end
    end
  end

  describe "#all_messages" do
    let(:child_chat) { described_class.create!(ai_model: ai_model, account: account, parent: chat) }
    let(:unrelated_chat) { described_class.create!(ai_model: ai_model, account: account) }

    before do
      create_message(role: :user, content: "parent msg", chat_record: chat)
      create_message(role: :assistant, content: "child msg", chat_record: child_chat)
      create_message(role: :user, content: "unrelated msg", chat_record: unrelated_chat)
    end

    it "includes messages from the chat itself" do
      contents = chat.all_messages.map(&:content)
      expect(contents).to include("parent msg")
    end

    it "includes messages from child chats" do
      contents = chat.all_messages.map(&:content)
      expect(contents).to include("child msg")
    end

    it "excludes messages from unrelated chats" do
      contents = chat.all_messages.map(&:content)
      expect(contents).not_to include("unrelated msg")
    end

    it "returns messages in chronological order" do
      timestamps = chat.all_messages.map(&:created_at)
      expect(timestamps).to eq(timestamps.sort)
    end

    context "with start_message:" do
      let!(:msg1) { create_message(role: :user, content: "first msg") }
      let!(:msg2) { create_message(role: :assistant, content: "second msg") }
      let!(:msg3) { create_message(role: :user, content: "third msg") }

      it "returns only messages from start_message onward" do
        contents = chat.all_messages(start_message: msg2).map(&:content)
        expect(contents).to include("second msg", "third msg")
        expect(contents).not_to include("first msg")
      end
    end
  end

  describe "after_commit :close_children_chats" do
    let(:child_open) { described_class.create!(ai_model: ai_model, account: account, parent: chat) }
    let(:child_already_closed) do
      described_class.create!(ai_model: ai_model, account: account, parent: chat).tap(&:status_closed!)
    end

    context "when the parent chat transitions to closed" do
      before do
        child_open
        child_already_closed
      end

      it "closes open children" do
        expect { chat.status_closed! }
          .to change { child_open.reload.status }.to("closed")
      end

      it "leaves already-closed children unchanged" do
        chat.status_closed!
        expect(child_already_closed.reload.status).to eq("closed")
      end

      it "does not close children when parent transitions to a non-closed status" do
        chat.status_active!
        expect(child_open.reload.status).to eq("open")
      end
    end
  end

  describe ".parent scope" do
    let!(:root_chat) { described_class.create!(ai_model: ai_model, account: account) }
    let!(:child_chat) { described_class.create!(ai_model: ai_model, account: account, parent: root_chat) }

    it "returns chats with no parent" do
      # `chat` is also a root chat (from top-level let)
      expect(described_class.parent).to include(root_chat, chat)
    end

    it "excludes child chats" do
      expect(described_class.parent).not_to include(child_chat)
    end
  end

  describe ".with_responses scope" do
    let!(:chat_with_assistant_msg) { described_class.create!(ai_model: ai_model, account: account) }
    let!(:chat_without_assistant_msg) { described_class.create!(ai_model: ai_model, account: account) }

    before do
      create_message(role: :assistant, content: "I can help", chat_record: chat_with_assistant_msg)
      create_message(role: :user, content: "hello", chat_record: chat_without_assistant_msg)
    end

    it "returns only chats that have at least one assistant message" do
      expect(described_class.with_responses).to include(chat_with_assistant_msg)
    end

    it "excludes chats with no assistant messages" do
      expect(described_class.with_responses).not_to include(chat_without_assistant_msg)
    end
  end

  describe ".recent scope" do
    let!(:older_chat) { described_class.create!(ai_model: ai_model, account: account) }
    let!(:newer_chat) { described_class.create!(ai_model: ai_model, account: account) }

    before do
      older_chat.update_columns(updated_at: 2.days.ago)
      newer_chat.update_columns(updated_at: 1.day.ago)
    end

    it "orders chats with the most recently updated first" do
      result = described_class.recent.where(id: [older_chat.id, newer_chat.id])
      expect(result.first).to eq(newer_chat)
      expect(result.last).to eq(older_chat)
    end
  end

  describe "#agent_instructions" do
    context "when agent is blank" do
      it "returns nil" do
        chat.agent = nil
        expect(chat.agent_instructions).to be_nil
      end
    end

    context "when the agent class has a callable instructions proc" do
      before { chat.agent = "Assistant::DeskAgent" }

      it "calls the proc and returns the result string" do
        result = chat.agent_instructions
        expect(result).to be_a(String)
        expect(result).to be_present
      end
    end

    context "when the agent class has a non-callable instructions value" do
      let(:stub_agent_class) do
        Class.new do
          def self.instructions
            "Static instructions string"
          end
        end
      end

      before do
        stub_const("Assistant::FakeStaticAgent", stub_agent_class)
        chat.agent = "Assistant::FakeStaticAgent"
      end

      it "returns the string directly" do
        expect(chat.agent_instructions).to eq("Static instructions string")
      end
    end
  end
end
