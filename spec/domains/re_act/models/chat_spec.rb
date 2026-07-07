# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Chat do
  let(:account) { create(:account) }

  def build_chat(**attrs)
    described_class.create!({account:, goal: "test goal", status: :pending}.merge(attrs))
  end

  describe "validations (replacing the §5.1 DB constraints — design §3.1)" do
    it "requires an account" do
      expect { described_class.create!(goal: "g", status: :pending) }
        .to raise_error(ActiveRecord::RecordInvalid, /Account/)
    end

    it "requires a goal" do
      expect { described_class.create!(account:, status: :pending) }
        .to raise_error(ActiveRecord::RecordInvalid, /Goal/)
    end

    it "requires spawning_tool_call on non-root chats" do
      root = build_chat
      expect { build_chat(parent: root, depth: 1) }
        .to raise_error(ActiveRecord::RecordInvalid, /Spawning tool call/)
    end

    it "allows a non-root chat with a spawning_tool_call" do
      root      = build_chat
      message   = root.messages.create!(role: "assistant", content: "delegating")
      tool_call = message.tool_calls.create!(tool_call_id: "tc-spawn", name: "sub_agent", arguments: {})
      child     = build_chat(parent: root, depth: 1, spawning_tool_call: tool_call)
      expect(child).to be_persisted
    end
  end

  describe "status enum (unprefixed — design §3.2)" do
    it "walks the RunAgent transitions" do
      chat = build_chat
      chat.running!
      expect(chat.reload.status).to eq("running")
      chat.completed!
      expect(chat.reload.status).to eq("completed")
    end

    it "round-trips through Assistant::Chat on the same row" do
      chat = build_chat
      chat.running!
      expect(Assistant::Chat.find(chat.id).status_running?).to be(true)
    end
  end

  describe "#resumable?" do
    it "is true exactly for awaiting_*/paused/blocked" do
      chat = build_chat
      described_class::RESUMABLE.each do |status|
        chat.update!(status:)
        expect(chat.resumable?).to be(true), "expected #{status} to be resumable"
      end
      chat.update!(status: :completed)
      expect(chat.resumable?).to be(false)
    end
  end

  describe "#tree / #root / #close!" do
    it "closes the resumable tree, skipping completed/failed (§5.2)" do
      root           = build_chat(status: :blocked)
      message        = root.messages.create!(role: "assistant", content: "d")
      tc1            = message.tool_calls.create!(tool_call_id: "t1", name: "a", arguments: {})
      tc2            = message.tool_calls.create!(tool_call_id: "t2", name: "b", arguments: {})
      pending_child  = build_chat(parent: root, depth: 1, spawning_tool_call: tc1, status: :awaiting_confirmation)
      done_child     = build_chat(parent: root, depth: 1, spawning_tool_call: tc2, status: :completed)

      expect(pending_child.root).to eq(root)
      expect(root.tree).to contain_exactly(root, pending_child, done_child)

      root.close!

      expect(root.reload.status).to eq("closed")
      expect(pending_child.reload.status).to eq("closed")
      expect(done_child.reload.status).to eq("completed")
    end
  end

  describe "#tree_cost" do
    it "sums input+output tokens across the tree's messages" do
      chat = build_chat
      chat.messages.create!(role: "assistant", content: "x", input_tokens: 10, output_tokens: 5)
      chat.messages.create!(role: "assistant", content: "y", input_tokens: 3, output_tokens: nil)
      expect(chat.tree_cost).to eq(18)
    end
  end

  describe "#order_messages_for_llm (private)" do
    subject(:ordered) { chat.send(:order_messages_for_llm, chat.messages.to_a) }

    let(:chat) { build_chat }

    it "drops tagged confirmation/decision messages, keeps everything else" do
      chat.messages.create!(role: "system", content: "instructions")
      chat.messages.create!(role: "user", content: "hi")
      chat.messages.create!(role: "assistant", content: "wants to run finish_session", kind: "confirmation")
      chat.messages.create!(role: "user", content: "approve", kind: "decision")
      real_final = chat.messages.create!(role: "assistant", content: "done")

      expect(ordered.map(&:kind)).to all(be_nil)
      expect(ordered).to include(real_final)
      expect(ordered.size).to eq(3)
    end
  end

  describe "#pending_marker / #pending_tool_call" do
    it "returns the latest unstamped tool message and its tool call" do
      chat      = build_chat
      message   = chat.messages.create!(role: "assistant", content: "calling archive")
      tool_call = message.tool_calls.create!(
        tool_call_id: "tc-1",
        name: "archive_city",
        arguments: {"city" => "Berlin"}
      )
      marker    = chat.messages.create!(
        role: "tool",
        content: "awaiting confirmation",
        assistant_tool_call_id: tool_call.id,
        tool_success: nil
      )
      chat.messages.create!(role: "tool", content: "done", tool_success: true)

      expect(chat.pending_marker).to eq(marker)
      expect(chat.pending_tool_call).to eq(tool_call)
    end

    it "returns nil when every tool message is stamped" do
      chat = build_chat
      chat.messages.create!(role: "tool", content: "done", tool_success: true)
      expect(chat.pending_marker).to be_nil
      expect(chat.pending_tool_call).to be_nil
    end
  end
end
