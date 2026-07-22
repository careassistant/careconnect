# spec/domains/re_act/task_scheduler_spec.rb
# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::TaskScheduler do
  let(:account) { create(:account) }
  subject(:scheduler) { described_class.new(account:) }

  def spawn_chat(goal: "start Neil")
    ReAct.spawn(ReAct::AssistantAgent, goal:, account:)
  end

  # A task whose chat is parked on a confirmation.
  def parked_task(label: "start Neil")
    chat = spawn_chat
    chat.update!(status: :awaiting_confirmation)
    ReAct::Task.create!(account_id: account.id, root_chat: chat, status: :parked, label:)
  end

  describe "#route" do
    it "spawns the first task when the account has none" do
      routing = scheduler.route("queue Carl for a haircut")
      expect(routing.chat.agent).to eq("ReAct::AssistantAgent")
      expect(routing.task.root_chat).to eq(routing.chat)
      expect(routing.task).to be_active
      expect(ReAct::Task.for_account(account).count).to eq(1)
    end

    it "continues the focused chat when nothing is parked" do
      first  = scheduler.route("start Neil")   # active, not parked
      second = scheduler.route("now finish it")
      expect(second.chat).to eq(first.chat)
      expect(ReAct::Task.for_account(account).count).to eq(1)
    end

    it "routes an answer to the focused parked task" do
      task    = parked_task
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(true)
      routing = scheduler.route("no, she's on leave")
      expect(routing.chat).to eq(task.root_chat)
      expect(routing.task).to eq(task)
    end

    it "spawns a NEW task when the message is not an answer to the focused parked task" do
      parked  = parked_task(label: "start Neil")
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
      routing = scheduler.route("queue customer mark")
      expect(routing.chat).not_to eq(parked.root_chat)
      expect(routing.chat.agent).to eq("ReAct::AssistantAgent")
      expect(parked.reload).to be_parked           # the parked task is untouched
      expect(ReAct::Task.for_account(account).open.map(&:label)).to include("start Neil")
    end

    it "treats an affirmative as an answer to the focused parked task without the reranker" do
      task    = parked_task
      expect(ReAct::Infrastructure::ResponseGate).not_to receive(:response_to_options?)
      routing = scheduler.route("yes")
      expect(routing.chat).to eq(task.root_chat)
    end

    it "closes an idle focused chat and spawns fresh" do
      first = scheduler.route("old business")
      first.chat.messages.create!(role: "assistant", content: "Done.", created_at: 7.hours.ago)
      first.task.update!(updated_at: 7.hours.ago)

      routing = scheduler.route("new business")
      expect(routing.chat).not_to eq(first.chat)
      expect(first.chat.reload.status).to eq("closed")
      expect(first.task.reload).to be_cancelled
    end
  end

  describe "#record_outcome" do
    it "marks a task done on a completed envelope" do
      task = parked_task
      scheduler.record_outcome(task:, envelope: {status: :completed, message: "Started."})
      expect(task.reload).to be_done
    end

    it "marks a task parked on a suspension envelope and refreshes the label" do
      task = ReAct::Task.create!(account_id: account.id, root_chat: spawn_chat, status: :active, label: "old")
      scheduler.record_outcome(task:, envelope: {status: :awaiting_confirmation, message: "Start Neil with Alice?"})
      expect(task.reload).to be_parked
      expect(task.label).to eq("Start Neil with Alice?")
    end
  end
end
