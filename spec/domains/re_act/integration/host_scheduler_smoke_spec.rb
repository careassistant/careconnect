# frozen_string_literal: true

require "rails_helper"
require "dry/container/stub"

# Offline smoke for the multi-task HOST SCHEDULER (ReAct::TaskScheduler wired
# through ReAct::ChatJob). Unlike the assistant_agent_*_smoke specs (live-LLM,
# VCR), the scheduler's routing needs no real model — the LLM is the agent's
# brain, which the scheduler only orchestrates — so this drives the REAL engine
# via ReActScripted (no LLM, no cassette), the same offline pattern cascade_spec
# uses.
#
# Both task-chats are AssistantAgent (same class), so they share one script,
# keyed by class name. That is fine here because both run only turn 0 (ask_user
# -> park) and neither is re-run through the engine, so the shared per-chat
# cursor never advances past 0.
RSpec.describe "ReAct host scheduler (offline smoke)", type: :model do
  let(:account) { create(:account) }
  let(:fence) { ReAct::Application::Signals::AtomicSignal::Fence.new }

  before do
    ReActScripted::Session.reset!
    ReAct::Container.enable_stubs!
    ReAct::Container.stub(:session_factory, ReActScripted::Session.factory)
    ReAct::Container.stub(
      :signal_factory,
      # rubocop:disable Lint/UnusedBlockArgument -- keyword contract RunAgent invokes with
      lambda do |root_chat_id:, run_at:|
        # ChatJob passes Time.zone.now; the real RedisFenceSignal does run_at.to_f
        # (redis_fence_signal.rb:61), so mirror that for the offline AtomicSignal.
        ReAct::Application::Signals::AtomicSignal.new(run_at: run_at.to_f, fence:)
      end
      # rubocop:enable Lint/UnusedBlockArgument
    )
    # No Redis in specs; ChatJob#clear_fence would otherwise hit it.
    allow(ReAct::Infrastructure::Signals::RedisFenceSignal).to receive(:clear!)
    # The cross-encoder is the ML detector — drive it deterministically. `false`
    # = "this message does not answer the parked prompt", i.e. a new intent.
    allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)

    # Every AssistantAgent task-chat runs the same one turn: ask the staff a
    # question, which parks the root as awaiting_input.
    ReActScripted::Session.script(
      "ReAct::AssistantAgent",
      [{tool: "ask_user", args: {"question" => "Which provider?", "options" => ["Alice", "Bob"]}}]
    )
  end

  after { ReAct::Container.unstub }

  def perform(message)
    ReAct::ChatJob.new.perform(account.id, {"message" => message})
  end

  def tasks = ReAct::Task.for_account(account).order(:id)

  it "spawns a new task-chat for a new request instead of denying the parked one, then resumes it" do
    # ── Turn 1: the first request parks on a question ────────────────────────
    perform("start Neil's session")

    task_a = tasks.sole
    chat_a = task_a.root_chat
    expect(task_a).to be_parked
    expect(chat_a.reload.status).to eq("awaiting_input")
    expect(chat_a.pending_tool_call.name).to eq("ask_user")

    # ── Turn 2: an unrelated new request arrives while Neil is parked ─────────
    # ResponseGate says it is not an answer to Neil's question, so the scheduler
    # starts a SECOND task-chat rather than feeding it into chat_a — the exact
    # bug this feature fixes (before, it became a denial on the parked action).
    perform("actually, queue Mark")

    expect(tasks.count).to eq(2)
    task_b = (tasks.to_a - [task_a]).sole
    chat_b = task_b.root_chat
    expect(chat_b).not_to eq(chat_a)
    expect(task_b).to be_parked
    expect(chat_b.reload.status).to eq("awaiting_input")

    # THE FIX, asserted: chat_a is completely untouched by the new request —
    # still parked on its own ask_user, its pending action intact, never
    # converted into an answer or a denial.
    expect(task_a.reload).to be_parked
    expect(chat_a.reload.status).to eq("awaiting_input")
    expect(chat_a.pending_tool_call.name).to eq("ask_user")

    # ── Turn 3: `resume` re-focuses the oldest parked task, no engine re-run ──
    # It re-broadcasts the parked chat's stored prompt (with its ask options).
    # Scope to that assistant reply — a bare `.with { }` block would also run
    # against the always-fired user-echo broadcast (content: {}).
    expect { perform("resume") }
      .to have_broadcasted_to(account.current_tenant)
      .from_channel(Assistant::ChatChannel)
      .with(
        a_hash_including(
          reply: a_hash_including(content: a_hash_including(options: %w[Alice Bob]))
        )
      )

    # No third task; both tasks still parked; Neil (oldest) is now the focused
    # task the scheduler would route the next bare message to.
    expect(tasks.count).to eq(2)
    expect(task_a.reload).to be_parked
    expect(ReAct::Task.for_account(account).open.first).to eq(task_a)
  end
end
