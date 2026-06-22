# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator do
  describe "#compute_allowed_writes" do
    subject(:orchestrator) do
      msgs = double("messages", by: double("scoped", last: nil))
      described_class.new(chat: double("chat", messages: msgs))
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

  describe "read-lane failure fallback" do
    let(:chat) { create(:assistant_chat) }

    it "replies with DeskAgent::READ_FAILURE_REPLY when a desk read raises" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      desk = instance_double(Assistant::DeskAgent)
      allow(Assistant::DeskAgent).to receive(:create_agent!).and_return(desk)
      allow(desk).to receive(:ask).and_raise(StandardError, "boom")

      described_class.new(chat: chat).call(message: "how's today going?")

      last = chat.messages.by(:assistant).last
      expect(JSON.parse(last.content)["message"]).to eq(Assistant::DeskAgent::READ_FAILURE_REPLY)
    end
  end

  describe "read-lane charts" do
    let(:chat) { create(:assistant_chat) }

    it "replaces the LLM chart directive with server-computed rows" do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)

      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      desk     = instance_double(Assistant::DeskAgent)
      response = instance_double(RubyLLM::Message, content: {
        "status" => "done",
        "message" => "Here's the breakdown.",
        "charts" => [
          {"type" => "bar", "title" => "Orders by status", "series" => [
            {"label" => "Orders", "model" => "orders", "metric" => "count", "group_by" => "status"}
          ]}
        ]
      })
      allow(Assistant::DeskAgent).to receive(:create_agent!).and_return(desk)
      allow(desk).to receive(:ask).and_return(response)

      described_class.new(chat: chat).call(message: "orders by status")

      charts = JSON.parse(chat.messages.by(:assistant).last.content)["charts"]
      expect(charts.size).to eq(1)
      buckets = charts.first["rows"].to_h { |r| [r["x"], r["Orders"]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end
  end

  describe "#route_dispatch — unfulfilled" do
    let(:chat) { create(:assistant_chat) }
    let(:orchestrator) { described_class.new(chat: chat) }

    let(:parsed) do
      Assistant::ParsedDispatchResponse.from_content(
        {
          "status" => "unfulfilled",
          "confirmation_message" => "I can't list customer types, but patronage shows regular vs walk-in."
        }.to_json
      )
    end

    it "surfaces the dispatch's confirmation_message instead of PARSE_FAILURE_REPLY" do
      orchestrator.send(
        :route_dispatch,
        category: :customer_ops,
        gate: :closed,
        prior_status: nil,
        parsed: parsed,
        chat_dispatch: nil
      )

      msg = chat.reload.messages.where(role: "assistant").last
      expect(msg.resolve_text).to eq("I can't list customer types, but patronage shows regular vs walk-in.")
      expect(msg.resolve_text).not_to eq(described_class::PARSE_FAILURE_REPLY)
    end
  end
end
