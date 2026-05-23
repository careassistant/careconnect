# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator do
  describe "#compute_allowed_writes" do
    subject(:orchestrator) do
      msgs = double("messages", by: double("scoped", last: nil))
      described_class.new(chat: double("chat", assistant_messages: msgs))
    end

    let(:queue_class) { Assistant::Tools::QueueCustomer }
    let(:start_class) { Assistant::Tools::StartQueuedSession }
    let(:finish_class) { Assistant::Tools::FinishSession }
    let(:find_customer) { Assistant::Tools::FindCustomer }

    it "returns named writes when both invariants hold (gate open + prior confirmation)" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[finish_session find_customer],
        category: :session_ops,
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to include(finish_class, find_customer)
    end

    it "passes trusted writes through regardless of gate or prior_status" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer start_queued_session find_customer],
        category: :session_ops,
        gate: :closed,
        prior_status: nil
      )

      expect(result).to include(find_customer, queue_class, start_class)
    end

    it "strips non-trusted writes when prior_status is not confirmation" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[finish_session find_customer],
        category: :session_ops,
        gate: :open,
        prior_status: nil
      )

      expect(result).to include(find_customer)
      expect(result).not_to include(finish_class)
    end

    it "strips non-trusted writes when gate is closed" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[finish_session find_customer],
        category: :session_ops,
        gate: :closed,
        prior_status: "confirmation"
      )

      expect(result).to include(find_customer)
      expect(result).not_to include(finish_class)
    end

    it "filters tools not in the category whitelist" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[finish_session count_walk_ins_today],
        category: :customer_ops,
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to be_empty
    end

    it "tolerates unknown tool names by ignoring them" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: %w[queue_customer ghost_tool],
        category: :session_ops,
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to include(queue_class)
    end

    it "tolerates nil entries inside named by skipping them" do
      result = orchestrator.send(
        :compute_allowed_writes,
        named: [nil, "queue_customer", nil],
        category: :session_ops,
        gate: :open,
        prior_status: "confirmation"
      )

      expect(result).to include(queue_class)
    end
  end
end
