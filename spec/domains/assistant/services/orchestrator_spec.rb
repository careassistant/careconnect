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
      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)
      allow(desk).to receive(:ask).and_raise(StandardError, "boom")

      described_class.new(chat: chat).call(message: "how's today going?")

      last = chat.messages.by(:assistant).last
      expect(JSON.parse(last.content)["message"]).to eq(Assistant::DeskAgent::READ_FAILURE_REPLY)
    end
  end

  describe "read-lane charts" do
    let(:chat) { create(:assistant_chat) }
    let(:desk) { create(:assistant_chat, parent: chat, agent: Assistant::DeskAgent.name) }

    it "derives server-computed charts from the analyze calls that ran this turn" do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)

      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      orchestrator = described_class.new(chat: chat)
      allow(orchestrator).to receive(:resolve_desk_chat).and_return(desk)

      # Simulate the desk turn: the agent runs an `analyze` call (recorded as a
      # tool call), reads the request as a "line" chart via chart_hint, and
      # returns its structured text answer.
      allow(desk).to receive(:ask) do
        msg = desk.messages.create!(role: :assistant)
        msg.tool_calls.create!(
          tool_call_id: SecureRandom.uuid,
          name: Assistant::ChartDeriver::ANALYZE_TOOL_NAME,
          arguments: {"model" => "orders", "metric" => "count", "group_by" => "status"}
        )
        instance_double(
          RubyLLM::Message,
          content: {"status" => "done", "message" => "Here's the breakdown.", "chart_hint" => {"type" => "line"}}
        )
      end

      orchestrator.call(message: "orders by status")

      content = JSON.parse(chat.messages.by(:assistant).last.content)
      expect(content).not_to have_key("chart_hint") # internal-only, stripped before persist
      charts  = content["charts"]
      expect(charts.size).to eq(1)
      expect(charts.first["type"]).to eq("line") # hint overrode the inferred "bar"
      buckets = charts.first.fetch("rows").to_h { |r| [r["x"], r["Count"]] }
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

  describe "#route_dispatch — pending" do
    let(:chat) { create(:assistant_chat) }
    let(:orchestrator) { described_class.new(chat: chat) }
    let(:parsed) do
      Assistant::ParsedDispatchResponse.from_content(
        {"status" => "pending", "confirmation_message" => "Which service do you want?"}.to_json
      )
    end

    it "emits a :confirmation status reply with the pending message" do
      orchestrator.send(:route_dispatch, category: :customer_ops, gate: :closed, prior_status: nil, parsed: parsed, chat_dispatch: nil)
      payload = JSON.parse(chat.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("confirmation")
      expect(payload["message"]).to eq("Which service do you want?")
    end

    it "stores awaiting='pending' on the parent chat" do
      orchestrator.send(:route_dispatch, category: :customer_ops, gate: :closed, prior_status: nil, parsed: parsed, chat_dispatch: nil)
      expect(chat.reload.ai_session).to include("awaiting" => "pending", "category" => "customer_ops")
    end
  end

  describe "#route_dispatch — confirmation" do
    let(:chat) { create(:assistant_chat) }
    let(:orchestrator) { described_class.new(chat: chat) }
    let(:parsed) do
      Assistant::ParsedDispatchResponse.from_content(
        {"status" => "confirmation", "confirmation_message" => "Queue John Smith for haircut?", "options" => []}.to_json
      )
    end

    it "emits a :confirmation status reply with the message" do
      orchestrator.send(:route_dispatch, category: :customer_ops, gate: :closed, prior_status: nil, parsed: parsed, chat_dispatch: nil)
      payload = JSON.parse(chat.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("confirmation")
      expect(payload["message"]).to eq("Queue John Smith for haircut?")
    end

    it "stores awaiting='confirmation' on the parent chat" do
      orchestrator.send(:route_dispatch, category: :customer_ops, gate: :closed, prior_status: nil, parsed: parsed, chat_dispatch: nil)
      expect(chat.reload.ai_session).to include("awaiting" => "confirmation", "category" => "customer_ops")
    end
  end

  describe "#route_dispatch — unrecognised status" do
    let(:chat) { create(:assistant_chat) }
    let(:orchestrator) { described_class.new(chat: chat) }
    let(:parsed) do
      Assistant::ParsedDispatchResponse.from_content(
        {"status" => "unknown_status", "confirmation_message" => ""}.to_json
      )
    end

    it "falls through to PARSE_FAILURE_REPLY" do
      orchestrator.send(:route_dispatch, category: :customer_ops, gate: :closed, prior_status: nil, parsed: parsed, chat_dispatch: nil)
      payload = JSON.parse(chat.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("failure")
      expect(payload["message"]).to eq(described_class::PARSE_FAILURE_REPLY)
    end
  end

  describe ".call — resolve_desk_chat idle desk replacement" do
    let(:chat) { create(:assistant_chat) }

    it "closes a desk chat whose last assistant message is over an hour old and opens a fresh one" do
      stale_desk = Assistant::DeskAgent.create_agent!(parent: chat)
      travel_to(2.hours.ago) { stale_desk.messages.create!(role: :assistant, content: "old answer") }

      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      fresh_reply = instance_double(
        "RubyLLM::Message",
        content: {"status" => "done", "message" => "Fresh numbers."}
      )
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(fresh_reply)

      described_class.new(chat: chat).call(message: "how's today?")

      expect(stale_desk.reload.status_closed?).to be true
      expect(chat.children.status_open.where(agent: Assistant::DeskAgent.name).count).to eq(1)
    end
  end

  describe ".call — general failure rescue" do
    let(:chat) { create(:assistant_chat) }

    it "records a :failure assistant message and marks the chat as error when the pipeline raises unexpectedly" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_raise(StandardError, "classifier down")
      allow(Sentry).to receive(:capture_exception)

      described_class.new(chat: chat).call(message: "queue someone")

      payload = JSON.parse(chat.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("failure")
      expect(chat.reload.status_error?).to be true
      expect(Sentry).to have_received(:capture_exception)
    end
  end

  describe "#dispatch_continuation? (ResponseGate routing)" do
    let(:chat) { double("chat", ai_session: {"category" => "session_ops", "awaiting" => "confirmation"}) }
    let(:previous_message) { double("assistant_message") }

    subject(:orchestrator) { described_class.new(chat: chat, previous_message: previous_message) }

    def context(options:, **overrides)
      Assistant::PendingPromptContext::Context.new(
        options: options,
        frame_anchor: "frame",
        prior_user_message: "queue Bob",
        catalog: ["shampoo"],
        entities: {"her" => "Maria"},
        **overrides
      )
    end

    before { allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(false) }

    it "routes a bounded prompt through response_to? with option labels" do
      allow(Assistant::PendingPromptContext).to receive(:build).and_return(context(options: %w[Alice Bob]))
      expect(Assistant::DiscourseContinuity).to receive(:response_to?)
        .with("Alice", options: %w[Alice Bob]).and_return(true)
      expect(orchestrator.send(:dispatch_continuation?, "Alice")).to be(true)
    end

    it "routes an open-ended prompt through response_to? with frame/prior/catalog/entities" do
      allow(Assistant::PendingPromptContext).to receive(:build).and_return(context(options: []))
      expect(Assistant::DiscourseContinuity).to receive(:response_to?)
        .with("add a shampoo",
          frame_anchor: "frame",
          prior_user_message: "queue Bob",
          catalog: ["shampoo"],
          entities: {"her" => "Maria"})
        .and_return(false)
      expect(orchestrator.send(:dispatch_continuation?, "add a shampoo")).to be(false)
    end

    it "short-circuits an explicit affirmative without invoking ResponseGate" do
      allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(true)
      expect(Assistant::PendingPromptContext).not_to receive(:build)
      expect(Assistant::DiscourseContinuity).not_to receive(:response_to?)
      expect(orchestrator.send(:dispatch_continuation?, "sige")).to be(true)
    end
  end

  describe "#resolve_category (trusted client classification)" do
    let(:chat) { double("chat", ai_session: nil, id: 1) } # not awaiting → fresh branch
    let(:previous_message) { double("assistant_message") }

    def orchestrator_with(client)
      described_class.new(chat: chat, previous_message: previous_message, client_classification: client)
    end

    it "uses the trusted client category and skips server classification" do
      client = instance_double(Assistant::ClientClassification, category: :session_ops)
      expect(Assistant::CategoryClassifier).not_to receive(:classify)

      expect(orchestrator_with(client).send(:resolve_category, "queue Carl")).to eq(:session_ops)
    end

    it "falls back to server classification when the client category is untrusted" do
      client = instance_double(Assistant::ClientClassification, category: nil)
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)

      expect(orchestrator_with(client).send(:resolve_category, "revenue this week")).to eq(:analytics)
      expect(Assistant::CategoryClassifier).to have_received(:classify).with("revenue this week")
    end

    it "defaults to a null client classification that always falls back" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:lookup)

      orchestrator = described_class.new(chat: chat, previous_message: previous_message)
      expect(orchestrator.send(:resolve_category, "find Bob")).to eq(:lookup)
    end
  end

  describe "#topic_shifted? (trusted client signal)" do
    let(:chat) { double("chat", messages: double("messages", by: double("scoped", order: double("ordered", last: [])))) }
    let(:previous_message) { double("assistant_message") }

    def orchestrator_with(client)
      described_class.new(chat: chat, previous_message: previous_message, client_classification: client)
    end

    it "honours a trusted client topic_shift without an embedding call" do
      client = instance_double(Assistant::ClientClassification, topic_shift: true)
      expect(Assistant::DiscourseContinuity).not_to receive(:topic_shift?)

      expect(orchestrator_with(client).send(:topic_shifted?, "report revenue")).to be(true)
    end

    it "honours a trusted client false (continuation) without an embedding call" do
      client = instance_double(Assistant::ClientClassification, topic_shift: false)
      expect(Assistant::DiscourseContinuity).not_to receive(:topic_shift?)

      expect(orchestrator_with(client).send(:topic_shifted?, "and last week")).to be(false)
    end

    it "falls back to DiscourseContinuity when the client signal is absent" do
      client = instance_double(Assistant::ClientClassification, topic_shift: nil)
      allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(true)

      expect(orchestrator_with(client).send(:topic_shifted?, "something new")).to be(true)
      expect(Assistant::DiscourseContinuity).to have_received(:topic_shift?)
    end
  end

  describe "#resolve_category (topic-shift discard)" do
    let(:open_children) { double("open_children", find_each: nil) }
    let(:chat) do
      double(
        "chat",
        ai_session: {"category" => "session_ops", "awaiting" => "confirmation"},
        children: double("children", status_open: open_children)
      )
    end
    let(:previous_message) { double("assistant_message") }

    subject(:orchestrator) { described_class.new(chat: chat, previous_message: previous_message) }

    before do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      allow(Assistant::SessionStore).to receive(:clear)
    end

    it "reuses the pending category and never discards when the message continues" do
      allow(orchestrator).to receive(:continuation?).and_return(true)

      expect(orchestrator.send(:resolve_category, "yes")).to eq(:session_ops)
      expect(Assistant::SessionStore).not_to have_received(:clear)
    end

    it "discards the session and closes the open children on a non-continuation topic shift" do
      allow(orchestrator).to receive(:continuation?).and_return(false)
      allow(orchestrator).to receive(:topic_shifted?).and_return(true)

      expect(orchestrator.send(:resolve_category, "report revenue")).to eq(:analytics)
      expect(Assistant::SessionStore).to have_received(:clear).with(chat)
      expect(open_children).to have_received(:find_each)
    end

    it "re-classifies without discarding when the message is not a topic shift" do
      allow(orchestrator).to receive(:continuation?).and_return(false)
      allow(orchestrator).to receive(:topic_shifted?).and_return(false)

      expect(orchestrator.send(:resolve_category, "hmm")).to eq(:analytics)
      expect(Assistant::SessionStore).not_to have_received(:clear)
    end
  end
end
