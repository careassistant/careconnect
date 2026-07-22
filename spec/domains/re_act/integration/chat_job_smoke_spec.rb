# frozen_string_literal: true

require "rails_helper"

# LIVE smoke for the multi-task HOST SCHEDULER, driven through the real host
# entry point ReAct::ChatJob#perform (not ReAct.run directly, like the other
# smokes) — so it exercises the whole host stack end to end against a real LLM:
#   ChatJob -> TaskScheduler routing -> ReAct.run (real AssistantAgent + mistral
#   leaves) -> record_outcome -> ReAct::Task lifecycle.
#
# Its own describe string ("ReAct ChatJob smoke") gives it its own cassette
# namespace (spec/cassettes/re_act_chat_job_smoke/...), separate from the
# "ReAct AssistantAgent smoke" family. Recording and replay run under the frozen
# ReActSmoke::RECORDED_AT clock (spec/support/re_act_smoke.rb).
#
# RECORD (needs live MISTRAL_API_KEY + DEEPSEEK_API_KEY, loaded from .env.test*;
# makes real, paid LLM calls). Replay afterwards needs neither:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/chat_job_smoke_spec.rb
#
# The local cross-encoder (ReAct::Infrastructure::ResponseGate) is stubbed: it
# is a deterministic local model with its own tests, and this smoke is about the
# LLM + engine + scheduler integration, not the reranker's judgment.
RSpec.describe "ReAct ChatJob smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  def perform(message)
    ReAct::ChatJob.new.perform(account.id, {"message" => message})
  end

  def tasks = ReAct::Task.for_account(account).order(:id)

  # match_requests_on drops body matching for the same reason as the lifecycle
  # smoke: later turns' outgoing bodies embed id-derived codes whose seconds
  # jitter under the ticking smoke clock.
  it "parks a confirmation, then routes a new request to a SECOND task-chat instead of denying it",
    vcr: {match_requests_on: %i[method uri]} do
    # Dana already exists; a gated update_customer will park on the confirmation.
    # id pinned so her code is stable in the recorded conversation.
    create(:customer_record, id: 900_000_700, name: "Dana Cole")
    pin_next_id!("customer_records", 900_000_720) # the walk-in customer the agent creates on turn 2

    # ── Turn 1: a gated customer update routes through clerk and parks ─────────
    perform("Change Dana Cole's phone number to +12025550111.")

    task_a = tasks.sole
    chat_a = task_a.root_chat
    expect(task_a).to be_parked
    expect(chat_a.reload.status).to be_in(%w[awaiting_confirmation awaiting_input blocked])

    # ── Turn 2: an unrelated new request arrives while the update is parked ────
    # ResponseGate says it is not an answer to the pending confirmation, so the
    # scheduler starts a SECOND task-chat rather than feeding it into chat_a as a
    # denial (the bug this feature fixes).
    allow(ReAct::Infrastructure::ResponseGate).to receive(:response_to_options?).and_return(false)
    perform("actually, queue Walt Kline for a walk-in")

    expect(tasks.count).to eq(2)
    task_b = (tasks.to_a - [task_a]).sole
    expect(task_b.root_chat).not_to eq(chat_a)

    # THE FIX, asserted against a real LLM run: the update task is untouched —
    # still parked on its confirmation, never converted into an answer/denial.
    expect(task_a.reload).to be_parked
    expect(chat_a.reload.status).to be_in(%w[awaiting_confirmation awaiting_input blocked])
  end
end

# The :vcr smoke above stubs ResponseGate for determinism and CI-safety: the
# local cross-encoder is a multi-GB runtime download that the smoke's active
# WebMock would block on a cache miss, and CI excludes :reranker. This opt-in
# check closes the gap — it runs the REAL model (RUN_RERANKER_TESTS=1) and
# proves the stubbed verdict (false = new intent) is faithful for the exact
# turn-2 message the smoke sends.
RSpec.describe "ReAct ChatJob smoke — reranker fidelity", :reranker do
  it "the real cross-encoder agrees the smoke's turn-2 message is a new intent, not a decision" do
    verdict = ReAct::Infrastructure::ResponseGate.response_to_options?(
      "actually, queue Walt Kline for a walk-in", %w[Approve Deny]
    )
    expect(verdict).to be(false)
  end
end
