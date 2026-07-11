# frozen_string_literal: true

require "rails_helper"

# Elicitation and provider-attendance flows through the root: specialist
# ambiguity relayed via ask_user, a mid-elicitation topic change, and both
# gated attendance tools (late directly, unavailable via the reason relay).
#
# Part of the "ReAct AssistantAgent smoke" family — the shared top-level
# describe string keeps cassette paths stable across the file split; both
# recording and replay run under the frozen ReActSmoke::RECORDED_AT clock
# (spec/support/re_act_smoke.rb). Re-record with:
#   RERECORD_CASSETTES=1 with-rvm bin/rspec --tag mistral \
#     spec/domains/re_act/integration/assistant_agent_elicitation_smoke_spec.rb
RSpec.describe "ReAct AssistantAgent smoke", :mistral, :vcr do
  include_context "ReAct smoke clock"

  let(:account) { create(:account) }

  # Elicitation ask-vs-assume boundary when a SPECIALIST itself can't resolve a
  # name (spec §11.4, distinct from the "ambiguous routing target" test in
  # assistant_agent_smoke_spec.rb, which is about which specialist to pick —
  # this is about which customer within clerk's own domain). Three regular
  # customers share a first name, so clerk's find_customer returns all three as
  # equally-likely matches; clerk (ZERO_BUDGET elicitation) cannot ask, so it
  # reports the ambiguity back to the root — which then asks the staff member
  # directly via ask_user before ever delegating to session, per the root's own
  # role prompt ("Ask the staff member directly only if clerk itself can't
  # resolve one... that's genuine ambiguity, not a routing shortcut").
  context "with three same-first-name customers and an ambiguous walk-in queue request" do
    let!(:jamie_alvarez) { create(:customer_record, id: 900_000_900, name: "Jamie Alvarez") }
    let!(:jamie_reyes) { create(:customer_record, id: 900_000_901, name: "Jamie Reyes") }
    let!(:jamie_santos) { create(:customer_record, id: 900_000_902, name: "Jamie Santos") }

    it "asks which Jamie is meant, then queues the selected (first-created) customer",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Queue Jamie for a walk-in.", account:)
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:awaiting_input)
      # The root's own query surfaced the multi-match — the question must
      # come BEFORE any delegation (no clerk resolution child anymore).
      expect(chat.sub_chats).to be_empty
      expect(envelope[:options].map { |option| option[:label] }).to include(
        a_string_including("Jamie Alvarez"), a_string_including("Jamie Reyes"), a_string_including("Jamie Santos")
      )

      resumed = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "#{jamie_alvarez.full_name} (##{jamie_alvarez.code})"
      )
      expect(resumed[:status]).to eq(:completed)

      expect(Calendar::Event.status_upcoming.where(customer: jamie_alvarez)).to exist
      expect(Calendar::Event.status_upcoming.where(customer: [jamie_reyes, jamie_santos])).not_to exist
    end
  end

  # Mid-elicitation topic change: instead of answering the pending "which
  # Jamie" question, the follow-up message abandons the walk-in queue
  # request entirely and asks for something unrelated (a customer update).
  # ReAct.run always routes a message to a resumable chat as the "decision"
  # that resolves the pending ask_user call (re_act.rb#run — any reply is
  # stamped verbatim as the tool's Observation, whatever the model actually
  # asked); this proves the root doesn't get stuck trying to force that
  # reply into an answer for a question it no longer applies to, but
  # recognizes the pivot and runs the new request through its normal flow —
  # delegating to clerk, whose gated update_customer cascades up as
  # :awaiting_confirmation same as the full-lifecycle test.
  context "with three same-first-name customers and a mid-disambiguation topic change" do
    let!(:jamie_alvarez) { create(:customer_record, id: 900_001_100, name: "Jamie Alvarez") }
    let!(:jamie_reyes) { create(:customer_record, id: 900_001_101, name: "Jamie Reyes") }
    let!(:jamie_santos) { create(:customer_record, id: 900_001_102, name: "Jamie Santos") }

    it "abandons the pending walk-in disambiguation, then confirms and applies the update instead",
      vcr: {match_requests_on: %i[method uri]} do
      chat     = ReAct.spawn(ReAct::AssistantAgent, goal: "Queue Jamie for a walk-in.", account:)
      envelope = ReAct.run(chat:, run_at: Time.current.to_f)

      expect(envelope[:status]).to eq(:awaiting_input)

      pivoted = ReAct.run(
        chat:,
        run_at: Time.current.to_f,
        message: "Actually, never mind the walk-in — update #{jamie_alvarez.full_name} " \
                 "(##{jamie_alvarez.code})'s last name to Alvarado instead."
      )
      expect(pivoted[:status]).to eq(:awaiting_confirmation)
      expect(pivoted[:pending_tool]).to eq("update_customer")
      expect(jamie_alvarez.reload.full_name).to eq("Jamie Alvarez")

      updated = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(updated[:status]).to eq(:completed)
      expect(jamie_alvarez.reload.full_name).to include("Alvarado")

      expect(Calendar::Event.status_upcoming.where(customer: [jamie_alvarez, jamie_reyes, jamie_santos])).not_to exist
    end
  end

  # Provider attendance (root -> clerk -> mark_provider_late), gated the same
  # way update_customer/cancel_booking are in the lifecycle test. v3 has full
  # end-to-end coverage for this (orchestrator_flows_spec.rb "Mark provider
  # late end-to-end"); the ReAct tree only had unit-level proof
  # (mark_provider_late_spec.rb, clerk_agent_spec.rb wiring) before this.
  context "with a provider marked late through root delegation" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }

    it "confirms and marks Alice late for today", vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(ReAct::AssistantAgent, goal: "Mark Alice Cruz late today.", account:)

      parked = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("mark_provider_late")
      expect(alice.reload.late_on?(Date.current)).to be(false)

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(alice.reload.late_on?(Date.current)).to be(true)
    end
  end

  # Provider unavailable with the reason missing from the request — drives the
  # relay contract end-to-end: clerk cannot ask (ZERO_BUDGET) and must not
  # guess a reason, so its final answer surfaces the absent/sick/emergency_leave
  # choice as a question; the root's elicitation policy names exactly this case
  # ("a specialist's final answer is itself a question") and relays it via
  # ask_user before anything is written. The staff member's answer then flows
  # back down to clerk's gated mark_provider_unavailable.
  context "with a provider unavailable and no reason given" do
    let!(:alice) { create(:provider_profile, :fixed_code, name: "Alice Cruz") }

    it "relays the reason question, then confirms and marks Alice unavailable",
      vcr: {match_requests_on: %i[method uri]} do
      chat = ReAct.spawn(
        ReAct::AssistantAgent,
        goal: "Our provider Alice Cruz won't be coming in at all today — she didn't say why.",
        account:
      )

      asked   = ReAct.run(chat:, run_at: Time.current.to_f)
      expect(asked[:status]).to eq(:awaiting_input)
      # The three allowed reasons may arrive in the question text or as option
      # labels, depending on how the model phrases the relay — accept either.
      relayed = "#{asked[:message]} #{(asked[:options] || []).map { |option| option[:label] }.join(" ")}"
      expect(relayed).to match(/absent/i).and match(/sick/i).and match(/emergency/i)
      # Options must stay within what clerk named (plus a generic catch-all) —
      # an invented substantive option (e.g. "Vacation") would send clerk an
      # invalid reason if picked (role prompt: "offer exactly the choices the
      # specialist named").
      (asked[:options] || []).each do |option|
        expect(option[:label]).to match(/absent|sick|emergency|other|none/i)
      end
      expect(alice.reload.unavailable_on?(Date.current)).to be(false)

      parked = ReAct.run(chat:, run_at: Time.current.to_f, message: "She's sick.")
      expect(parked[:status]).to eq(:awaiting_confirmation)
      expect(parked[:pending_tool]).to eq("mark_provider_unavailable")
      expect(alice.reload.unavailable_on?(Date.current)).to be(false)

      confirmed = ReAct.run(chat:, run_at: Time.current.to_f, message: "approve")
      expect(confirmed[:status]).to eq(:completed)
      expect(alice.reload.unavailable_on?(Date.current)).to be(true)
    end
  end
end
