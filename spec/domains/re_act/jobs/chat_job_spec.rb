# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::ChatJob do
  let(:account) { create(:account) }

  before { allow(ReAct).to receive(:run).and_return({status: :completed}) }

  it "spawns a fresh AssistantAgent chat and passes the message as the first turn" do
    described_class.new.perform(account.id, {"message" => "queue Carl for a haircut"})

    chat = ReAct::Chat.sole
    expect(chat.agent).to eq("ReAct::AssistantAgent")
    # The goal is a static descriptor, never per-turn intent — the message
    # itself is the first user turn, same path as every later turn.
    expect(chat.goal).to eq(described_class::ASSISTANT_GOAL)
    expect(chat.account).to eq(account)
    expect(ReAct).to have_received(:run)
      .with(chat:, run_at: kind_of(Time), message: "queue Carl for a haircut")
  end

  it "resumes the account's engaged chat, passing the message as the next turn" do
    chat = ReAct.spawn(ReAct::AssistantAgent, goal: "queue Carl", account:)
    chat.messages.create!(role: "assistant", content: "Queued.", created_at: 5.minutes.ago)

    described_class.new.perform(account.id, {"message" => "now finish his session"})

    expect(ReAct::Chat.sole).to eq(chat)
    expect(ReAct).to have_received(:run)
      .with(chat:, run_at: kind_of(Time), message: "now finish his session")
  end

  it "closes an idle chat and spawns a fresh one" do
    stale = ReAct.spawn(ReAct::AssistantAgent, goal: "old business", account:)
    stale.messages.create!(role: "assistant", content: "Done.", created_at: 7.hours.ago)

    described_class.new.perform(account.id, {"message" => "new business"})

    expect(stale.reload.status).to eq("closed")
    fresh = ReAct::Chat.where.not(id: stale.id).sole
    expect(fresh.goal).to eq(described_class::ASSISTANT_GOAL)
    expect(ReAct).to have_received(:run).with(chat: fresh, run_at: kind_of(Time), message: "new business")
  end

  it "treats a chat with no messages as active based on its own age" do
    young = ReAct.spawn(ReAct::AssistantAgent, goal: "just spawned", account:)

    described_class.new.perform(account.id, {"message" => "hello?"})

    expect(ReAct::Chat.sole).to eq(young)
    expect(young.reload.status).not_to eq("closed")
  end

  it "accepts a plain String payload" do
    described_class.new.perform(account.id, "walk-in for Ana")

    expect(ReAct).to have_received(:run)
      .with(chat: ReAct::Chat.sole, run_at: kind_of(Time), message: "walk-in for Ana")
  end

  it "accepts a Hash payload with a symbol :message key" do
    described_class.new.perform(account.id, {message: "walk-in for Ana"})

    expect(ReAct).to have_received(:run)
      .with(chat: ReAct::Chat.sole, run_at: kind_of(Time), message: "walk-in for Ana")
  end

  it "flushes the per-turn broadcaster on each turn ReAct.run reports" do
    allow(ReAct::Broadcaster).to receive(:push)
    allow(ReAct).to receive(:run) do |**_kwargs, &on_turn|
      on_turn.call([])
      on_turn.call([])
      {status: :completed}
    end

    described_class.new.perform(account.id, {"message" => "queue Carl"})

    expect(ReAct::Broadcaster).to have_received(:push).twice
  end

  it "broadcasts the turn's steps as an ephemeral trace, excluding the final answer" do
    organization = account.current_tenant
    steps        = [
      ReAct::Domain::Steps::Thought.new(text: "Checking the queue"),
      ReAct::Domain::Steps::Action.new(tool_name: "list_queue", arguments: {}),
      ReAct::Domain::Steps::Observation.new(content: "1 waiting", success: true),
      ReAct::Domain::Steps::FinalAnswer.new(text: "Carl is next")
    ]
    allow(ReAct).to receive(:run) do |**_kwargs, &on_turn|
      on_turn.call(steps)
      {status: :completed}
    end

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including(
            "content" => a_hash_including(
              "status" => "ephemeral",
              "steps" => [
                a_hash_including("type" => "thought", "text" => "Checking the queue"),
                # NOTE: excluded
                # a_hash_including("type" => "action", "tool" => "list_queue"),
                # a_hash_including("type" => "observation", "content" => "1 waiting", "success" => true)
              ]
            )
          )
        )
      )
  end

  it "broadcasts the final answer as a non-ephemeral reply on completion" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :completed, message: "Carl is queued."})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including("role" => "assistant", "text" => "Carl is queued.")
        )
      )
  end

  it "broadcasts a failure reply when the run fails" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :failed, reason: :max_steps, message: "boom"})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including(
            "role" => "assistant",
            "text" => described_class::FAILURE_REPLY,
            "content" => a_hash_including("status" => "failure")
          )
        )
      )
  end

  it "persists the failure reply so a reload still shows it" do
    allow(ReAct).to receive(:run).and_return({status: :failed, reason: :max_steps, message: "boom"})

    described_class.new.perform(account.id, {"message" => "queue Carl"})

    message = ReAct::Chat.sole.messages.by(:assistant).last
    expect(message.content).to eq(described_class::FAILURE_REPLY)
  end

  describe "fence clearing" do
    before { allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!) }

    it "clears the fence when the run completes" do
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued."})

      described_class.new.perform(account.id, {"message" => "queue Carl"})

      expect(ReAct::Infrastructure::Signals::RedisFenceSignal)
        .to have_received(:clear!).with(ReAct::Chat.sole.id)
    end

    it "clears the fence when the run fails" do
      allow(ReAct).to receive(:run).and_return({status: :failed, reason: :max_steps, message: "boom"})

      described_class.new.perform(account.id, {"message" => "queue Carl"})

      expect(ReAct::Infrastructure::Signals::RedisFenceSignal)
        .to have_received(:clear!).with(ReAct::Chat.sole.id)
    end

    it "does not clear the fence when the run was superseded by a newer dispatch" do
      allow(ReAct).to receive(:run).and_return({status: :halted, reason: :superseded})

      described_class.new.perform(account.id, {"message" => "queue Carl"})

      expect(ReAct::Infrastructure::Signals::RedisFenceSignal).not_to have_received(:clear!)
    end

    it "does not clear the fence while the run is merely suspended, awaiting a reply" do
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Approve?"})

      described_class.new.perform(account.id, {"message" => "book carl"})

      expect(ReAct::Infrastructure::Signals::RedisFenceSignal).not_to have_received(:clear!)
    end
  end

  describe "ephemeral trace clearing" do
    it "clears the trace instead of replying when a completed run carries no message" do
      organization = account.current_tenant
      allow(ReAct).to receive(:run).and_return({status: :completed, message: nil})

      expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("thinking" => false, "clear_trace" => true))
    end

    it "clears the trace for an outcome that is neither completed, suspended, nor failed (e.g. paused)" do
      organization = account.current_tenant
      allow(ReAct).to receive(:run).and_return({status: :paused})

      expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("thinking" => false, "clear_trace" => true))
    end
  end

  it "echoes the user's message as a role-user reply" do
    organization = account.current_tenant

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including("role" => "user", "text" => "queue Carl", "time" => kind_of(Integer))
        )
      )
  end

  it "echoes the user's message before the run's own broadcasts" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued."})
    # The test adapter's broadcast log survives across examples (no
    # ActionCable::TestHelper here) — start this ordering assertion clean.
    ActionCable.server.pubsub.clear

    described_class.new.perform(account.id, {"message" => "queue Carl"})

    replies = ActionCable.server.pubsub
      .broadcasts(Assistant::ChatChannel.broadcasting_for(organization))
      .map { |raw| ActiveSupport::JSON.decode(raw) }
      .filter_map { |payload| payload["reply"] }
    expect(replies.first).to include("role" => "user", "text" => "queue Carl")
  end

  it "does not echo a blank message" do
    organization = account.current_tenant

    expect { described_class.new.perform(account.id, {"message" => ""}) }
      .not_to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(a_hash_including("reply" => a_hash_including("role" => "user")))
  end

  it "stops the thinking indicator on completion" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :completed, message: "Carl is queued."})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(a_hash_including("thinking" => false))
  end

  it "stops the thinking indicator when the run suspends" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Approve?"})

    expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
      .to have_broadcasted_to(organization)
      .from_channel(Assistant::ChatChannel)
      .with(a_hash_including("thinking" => false))
  end

  it "broadcasts the confirmation prompt with hold-gesture yes/no options" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return(
      {
        status: :awaiting_confirmation,
        message: "Book Carl for 2pm?",
        options: [{label: "Approve", value: "approve"}, {label: "Deny", value: "deny"}]
      }
    )

    expect { described_class.new.perform(account.id, {"message" => "book carl"}) }
      .to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "thinking" => false,
          "reply" => a_hash_including(
            "text" => "Book Carl for 2pm?",
            "content" => a_hash_including(
              "options" => [
                a_hash_including("label" => "Approve", "value" => "yes"),
                a_hash_including("label" => "Deny", "value" => "no")
              ]
            )
          )
        )
      )
  end

  it "broadcasts the ask_user question with the model's options" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return(
      {
        status: :awaiting_input,
        message: "Which branch?",
        options: [{label: "Downtown", value: "Downtown"}, {label: "Uptown", value: "Uptown"}]
      }
    )

    expect { described_class.new.perform(account.id, {"message" => "book"}) }
      .to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "reply" => a_hash_including(
            "text" => "Which branch?",
            "content" => a_hash_including(
              "options" => [
                a_hash_including("label" => "Downtown", "value" => "Downtown"),
                a_hash_including("label" => "Uptown", "value" => "Uptown")
              ]
            )
          )
        )
      )
  end

  it "broadcasts a failure reply instead of a trace-clear when the run fails" do
    organization = account.current_tenant
    allow(ReAct).to receive(:run).and_return({status: :failed, message: "boom"})

    expect { described_class.new.perform(account.id, {"message" => "book"}) }
      .to have_broadcasted_to(organization).from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          "thinking" => false,
          "reply" => a_hash_including("role" => "assistant", "content" => a_hash_including("status" => "failure"))
        )
      )
  end

  describe "confirm-decision normalization" do
    def awaiting_confirmation_chat
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      chat.messages.create!(role: "assistant", content: "Book Carl?", created_at: 1.minute.ago)
      chat.awaiting_confirmation!
      chat
    end

    it "rewrites an affirmative reply to 'approve' while awaiting confirmation" do
      chat = awaiting_confirmation_chat
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Book Carl?"})

      described_class.new.perform(account.id, {"message" => "yes"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "approve")
    end

    it "passes a non-affirmative reply through unchanged while awaiting confirmation" do
      chat = awaiting_confirmation_chat
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Book Carl?"})
      # "no, wrong time" isn't a BARE negative, so routing falls through to the
      # reranker (see TaskScheduler::NEGATIVE) — stub it deterministic so this
      # example tests normalize_decision, not the cross-encoder's judgment.
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(true)

      described_class.new.perform(account.id, {"message" => "no, wrong time"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "no, wrong time")
    end

    def blocked_root_with_pending_child(child_status)
      chat      = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      message   = chat.messages.create!(role: "assistant", content: "delegating", created_at: 1.minute.ago)
      tool_call = message.tool_calls.create!(tool_call_id: "tc-spawn", name: "session", arguments: {})
      ReAct::Chat.create!(
        agent: "ReAct::AssistantAgent",
        goal: "delegated",
        account:,
        parent: chat,
        depth: 1,
        status: child_status,
        spawning_tool_call: tool_call
      )
      chat.blocked!
      chat
    end

    it "rewrites an affirmative when a delegated confirmation parks the root as blocked" do
      chat = blocked_root_with_pending_child(:awaiting_confirmation)
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Start?"})

      described_class.new.perform(account.id, {"message" => "yes"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "approve")
    end

    it "passes an affirmative through when the delegated pending action awaits input" do
      chat = blocked_root_with_pending_child(:awaiting_input)
      allow(ReAct).to receive(:run).and_return({status: :awaiting_input, message: "Which?"})

      described_class.new.perform(account.id, {"message" => "yes"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "yes")
    end

    it "echoes what the user typed, not the normalized decision" do
      awaiting_confirmation_chat
      organization = account.current_tenant
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Booked."})

      expect { described_class.new.perform(account.id, {"message" => "yes"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("reply" => a_hash_including("role" => "user", "text" => "yes")))
    end

    it "does not rewrite an affirmative-looking answer while awaiting input" do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      chat.messages.create!(role: "assistant", content: "Which branch?", created_at: 1.minute.ago)
      chat.awaiting_input!
      allow(ReAct).to receive(:run).and_return({status: :awaiting_input, message: "Which branch?"})

      described_class.new.perform(account.id, {"message" => "yes"})

      expect(ReAct).to have_received(:run).with(chat:, run_at: kind_of(Time), message: "yes")
    end
  end

  describe "chart attachment" do
    def analytics_delegation(root_chat, tool_call_id: "tc-analytics")
      message   = root_chat.messages.create!(role: "assistant", content: "delegating", created_at: 1.minute.ago)
      tool_call = message.tool_calls.create!(tool_call_id:, name: "analytics", arguments: {goal: "revenue by status"})
      ReAct::Chat.create!(
        agent: ReAct::AnalyticsAgent.name,
        goal: "revenue by status",
        account: root_chat.account,
        parent: root_chat,
        depth: 1,
        status: :active,
        spawning_tool_call: tool_call
      )
    end

    def record_analyze_call(chat, args)
      message = chat.messages.create!(role: "assistant", content: "", created_at: 30.seconds.ago)
      message.tool_calls.create!(tool_call_id: "tc-analyze-#{message.id}", name: "analyze", arguments: args)
    end

    def record_final_answer(chat, message: "Here's revenue by status.", chart_hint: nil)
      content_raw               = {"message" => message}
      content_raw["chart_hint"] = chart_hint if chart_hint
      chat.messages.create!(role: "assistant", content_raw:, created_at: 10.seconds.ago)
    end

    it "attaches a chart derived from the analytics delegation's analyze calls" do
      organization = account.current_tenant
      create(:commerce_order, :completed).update_columns(total_cents: 100_00)
      create(:commerce_order, status: :draft)

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics = analytics_delegation(root_chat)
      record_analyze_call(analytics, {"model" => "orders", "metric" => "revenue", "group_by" => "status"})
      record_final_answer(analytics)
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Revenue by status is shown."})

      expect { described_class.new.perform(account.id, {"message" => "revenue by status"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(
          a_hash_including(
            "reply" => a_hash_including(
              "content" => a_hash_including(
                "charts" => [a_hash_including("type" => "bar", "title" => "Revenue by Status")]
              )
            )
          )
        )
    end

    it "honors chart_hint from the analytics chat's own final answer" do
      organization = account.current_tenant
      create(:commerce_order, :completed)

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics = analytics_delegation(root_chat)
      record_analyze_call(analytics, {"model" => "orders", "metric" => "count", "group_by" => "day"})
      record_final_answer(analytics, chart_hint: {"type" => "bar"}) # inferred would be "line"
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Here you go."})

      expect { described_class.new.perform(account.id, {"message" => "orders by day"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(
          a_hash_including(
            "reply" => a_hash_including(
              "content" => a_hash_including("charts" => [a_hash_including("type" => "bar")])
            )
          )
        )
    end

    it "omits the charts key when the turn never delegated to analytics" do
      organization = account.current_tenant
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued."})

      # role: "assistant" disambiguates from the turn's own role: "user" echo
      # broadcast, which also carries content: {} (see broadcast_user_echo).
      expect { described_class.new.perform(account.id, {"message" => "queue Carl"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("reply" => a_hash_including("role" => "assistant", "content" => {})))
    end

    it "delivers the text reply and omits charts when chart derivation raises" do
      organization = account.current_tenant
      root_chat    = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics_delegation(root_chat)
      allow(ReAct::ChartDeriver).to receive(:call).and_raise(StandardError, "boom")
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Queued anyway."})

      expect { described_class.new.perform(account.id, {"message" => "revenue"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("reply" => a_hash_including("text" => "Queued anyway.", "content" => {})))
    end

    it "persists the derived chart onto the root message's content_raw for a later history reload" do
      create(:commerce_order, :completed).update_columns(total_cents: 100_00)
      create(:commerce_order, status: :draft)

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics = analytics_delegation(root_chat)
      record_analyze_call(analytics, {"model" => "orders", "metric" => "revenue", "group_by" => "status"})
      record_final_answer(analytics)
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Revenue by status is shown."})

      described_class.new.perform(account.id, {"message" => "revenue by status"})

      persisted = root_chat.messages.by(:assistant).untagged.order(:created_at, :id).last
      expect(persisted.content_raw).to include("charts" => [a_hash_including("type" => "bar", "title" => "Revenue by Status")])

      # Read through Assistant::Message — a different AR class over this SAME
      # assistant_messages row, and what the history/page-reload endpoint
      # (Api::Assistant::MessagesController) actually queries. The chart must
      # survive there too, not just in the live broadcast payload above.
      reloaded = Assistant::Message.find(persisted.id)
      expect(reloaded.message_record.dig("reply", "content")).to include("charts" => [a_hash_including("type" => "bar")])
    end

    it "does not resurface an earlier turn's analytics chart on a later, unrelated turn" do
      organization = account.current_tenant
      create(:commerce_order, :completed)

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      analytics = analytics_delegation(root_chat)
      record_analyze_call(analytics, {"model" => "orders", "metric" => "revenue", "group_by" => "status"})
      record_final_answer(analytics)
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Revenue by status is shown."})
      # Turn 1 completes (would produce a chart if this were the boundary).
      described_class.new.perform(account.id, {"message" => "revenue by status"})

      # Turn 2: a later, untagged user message lands on the root — this is the
      # NEW boundary. Nothing about turn 2 touches analytics.
      root_chat.messages.create!(role: "user", content: "queue Carl instead", created_at: 1.second.from_now)
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Carl is queued."})

      expect { described_class.new.perform(account.id, {"message" => "queue Carl instead"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including("reply" => a_hash_including("role" => "assistant", "content" => {})))
    end
  end

  describe "reset" do
    it "matches bare reset/restart/start over, with optional trailing punctuation or whitespace" do
      ["reset", "restart", "start over", "Reset", "RESET", "reset.", "reset!", " reset  ", "start over."]
        .each do |message|
          expect(described_class::RESET).to match(message), "expected #{message.inspect} to match"
        end
    end

    it "does not match a real request that merely contains the word reset" do
      ["reset Bob's appointment", "can you reset", "restarting"].each do |message|
        expect(described_class::RESET).not_to match(message), "expected #{message.inspect} not to match"
      end
    end

    context "with an engaged chat" do
      def engaged_chat
        chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
        chat.messages.create!(role: "assistant", content: "Queued.", created_at: 1.minute.ago)
        chat
      end

      before do
        allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:signal!)
        allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!)
      end

      it "broadcasts the reset confirmation instead of running the turn" do
        engaged_chat
        organization = account.current_tenant

        expect { described_class.new.perform(account.id, {"message" => "reset"}) }
          .to have_broadcasted_to(organization)
          .from_channel(Assistant::ChatChannel)
          .with(
            a_hash_including(
              "thinking" => false,
              "reply" => a_hash_including("role" => "assistant", "text" => described_class::RESET_REPLY)
            )
          )
        expect(ReAct).not_to have_received(:run)
      end

      it "closes the whole chat tree" do
        chat = engaged_chat

        described_class.new.perform(account.id, {"message" => "reset"})

        expect(chat.reload.status).to eq("closed")
      end

      it "persists the reset confirmation as a real message on the chat" do
        chat = engaged_chat

        described_class.new.perform(account.id, {"message" => "reset"})

        expect(chat.messages.by(:assistant).last.content).to eq(described_class::RESET_REPLY)
      end

      it "signals a halt and clears the fence" do
        chat = engaged_chat

        described_class.new.perform(account.id, {"message" => "reset"})

        expect(ReAct::Infrastructure::Signals::RedisFenceSignal).to have_received(:signal!).with(chat.id, :halt)
        expect(ReAct::Infrastructure::Signals::RedisFenceSignal).to have_received(:clear!).with(chat.id)
      end

      # assistant_chats is shared with Assistant::Chat (design §3.2), whose rows
      # carry no goal. Closing must not reach across the domain boundary and
      # trip ReAct::Chat's goal presence validation.
      it "leaves the account's Assistant chats alone" do
        chat            = engaged_chat
        assistant_chat  = Assistant::Chat.create!(account:)

        expect { described_class.new.perform(account.id, {"message" => "reset"}) }
          .not_to raise_error

        expect(chat.reload.status).to eq("closed")
        expect(assistant_chat.reload.status).to eq("open")
      end
    end

    context "with no engaged chat" do
      before do
        allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:signal!)
        allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!)
      end

      it "still broadcasts the same reset confirmation" do
        organization = account.current_tenant

        expect { described_class.new.perform(account.id, {"message" => "reset"}) }
          .to have_broadcasted_to(organization)
          .from_channel(Assistant::ChatChannel)
          .with(
            a_hash_including(
              "thinking" => false,
              "reply" => a_hash_including("role" => "assistant", "text" => described_class::RESET_REPLY)
            )
          )
      end

      it "does not spawn a chat or touch the fence signal" do
        described_class.new.perform(account.id, {"message" => "reset"})

        expect(ReAct::Chat.count).to eq(0)
        expect(ReAct::Infrastructure::Signals::RedisFenceSignal).not_to have_received(:signal!)
        expect(ReAct::Infrastructure::Signals::RedisFenceSignal).not_to have_received(:clear!)
      end
    end

    it "still runs the turn through ReAct.run when the message merely mentions reset" do
      described_class.new.perform(account.id, {"message" => "reset Bob's appointment"})

      expect(ReAct).to have_received(:run)
    end
  end

  describe "multi-task scheduling" do
    it "starts a new task-chat instead of denying the parked one" do
      # First turn parks a confirmation on chat A (simulate by parking directly).
      chat_a = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      chat_a.update!(status: :awaiting_confirmation)
      ReAct::Task.create!(account_id: account.id, root_chat: chat_a, status: :parked, label: "start Neil")

      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Mark queued."})

      described_class.new.perform(account.id, {"message" => "queue customer mark"})

      # chat A is untouched (still parked, no denial injected)
      expect(chat_a.reload.status).to eq("awaiting_confirmation")
      # a new task-chat handled "queue customer mark"
      new_task = ReAct::Task.for_account(account).where.not(root_chat_id: chat_a.id).sole
      expect(ReAct).to have_received(:run).with(chat: new_task.root_chat, run_at: kind_of(Time), message: "queue customer mark")
    end

    it "records the task's outcome from the run envelope" do
      allow(ReAct).to receive(:run).and_return({status: :awaiting_confirmation, message: "Start Neil with Alice?"})
      described_class.new.perform(account.id, {"message" => "start neil with alice"})
      task = ReAct::Task.for_account(account).sole
      expect(task).to be_parked
      expect(task.label).to eq("Start Neil with Alice?")
    end
  end

  describe "task list + resume" do
    let(:organization) { account.current_tenant }

    it "attaches the open task list to the completion broadcast" do
      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Mark queued."})
      allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
      parked = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      parked.update!(status: :awaiting_confirmation)
      ReAct::Task.create!(account_id: account.id, root_chat: parked, status: :parked, label: "Start Neil with Alice?")

      expect { described_class.new.perform(account.id, {"message" => "queue mark"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including(reply: a_hash_including(role: "assistant"))) do |data|
          expect(data.dig(:reply, :content, :tasks)&.map { |t| t[:label] }).to include("Start Neil with Alice?")
        end
    end

    it "persists the open task list and reminder onto the completed reply for a later history reload" do
      # A separate task stays parked while this turn completes on the focused
      # chat, so the completion reply carries both the open-task list and the
      # one-shot reminder — and must keep them on a reload, not just live.
      parked      = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      parked.update!(status: :awaiting_confirmation)
      parked_task = ReAct::Task.create!(
        account_id: account.id, root_chat: parked, status: :parked, label: "Start Neil with Alice?"
      )
      parked_task.update!(updated_at: 1.hour.ago) # keep it behind the focused chat below

      root_chat = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      root_chat.messages.create!(role: "assistant", content: "Mark is queued.", created_at: 10.seconds.ago)
      ReAct::Task.create!(account_id: account.id, root_chat:, status: :active, label: "queue mark")

      allow(ReAct).to receive(:run).and_return({status: :completed, message: "Mark is queued."})

      described_class.new.perform(account.id, {"message" => "queue mark"})

      persisted = root_chat.messages.by(:assistant).untagged.order(:created_at, :id).last
      expect(persisted.content_raw).to include(
        "tasks" => [a_hash_including("label" => "Start Neil with Alice?", "status" => "parked")],
        "reminder" => a_string_including("Start Neil with Alice?")
      )

      # Read through Assistant::Message — the AR class the history/page-reload
      # endpoint queries. The task list + reminder must survive there too, not
      # only in the live broadcast payload.
      reloaded = Assistant::Message.find(persisted.id)
      expect(reloaded.message_record.dig("reply", "content")).to include(
        "tasks" => [a_hash_including("label" => "Start Neil with Alice?")],
        "reminder" => a_string_including("Start Neil with Alice?")
      )
    end

    it "re-focuses and re-surfaces the oldest parked task's prompt on 'resume' (no engine re-run)" do
      parked = ReAct.spawn(ReAct::AssistantAgent, goal: described_class::ASSISTANT_GOAL, account:)
      parked.update!(status: :awaiting_confirmation)
      parked.messages.by(:assistant).create!(content: "Start Neil with Alice?", kind: "confirmation")
      task   = ReAct::Task.create!(account_id: account.id, root_chat: parked, status: :parked, label: "Start Neil with Alice?")
      task.update!(updated_at: 1.hour.ago)

      expect(ReAct).not_to receive(:run)
      expect { described_class.new.perform(account.id, {"message" => "resume"}) }
        .to have_broadcasted_to(organization)
        .from_channel(Assistant::ChatChannel)
        .with(a_hash_including(reply: a_hash_including(role: "assistant"))) do |data|
          expect(data.dig(:reply, :text)).to eq("Start Neil with Alice?")
        end

      expect(task.reload.updated_at).to be > 2.minutes.ago # re-focused
      expect(task).to be_parked                              # still parked, ready to approve
    end
  end
end
