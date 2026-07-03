# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReactAgent end-to-end flows", :mistral do
  let(:chat) { create(:assistant_chat) }

  def call_agent(message)
    Assistant::ReactAgent.new(chat: chat).call(message: message)
    chat.reload.messages.where(role: "assistant").last.content
  end

  # Every ReactAgent reply is a {status, message, options} envelope now
  # (docs/assistant/react-agent-feature.md §11) — pull the human-facing text
  # back out for assertions that only care about wording.
  def message_of(reply)
    JSON.parse(reply)["message"]
  end

  def step_child
    chat.reload.children.where(agent: "Assistant::ReactAgent::StepAgent").order(:created_at).last
  end

  describe "New walk-in auto-create end-to-end" do
    # No customer exists for the named person → find_customer returns
    # no_matches, the ONLY case where the loop may create. The chain runs
    # create → queue → start in one turn (all trusted tools, no gate).
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "creates the customer, queues, and starts the session in one turn",
      vcr: {
        cassette_name: "features/assistant/react_walk_in_auto_create",
        match_requests_on: %i[method uri]
      } do
      # On replay the LLM emits the codes captured at record time; map hashid
      # lookups back to the records THIS run created (only one customer and
      # one queued event exist in this example).
      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        Customer::Record.order(:created_at).last || orig.call(*args)
      end
      allow(Calendar::Event).to receive(:find_by_hashid).and_wrap_original do |orig, code|
        Calendar::Event.status_upcoming.order(:created_at).last || orig.call(code)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? alice : orig.call(**args)
      end

      expect do
        call_agent("walk-in Zed Newman with Alice for haircut")
      end.to change(Customer::Record, :count).by(1)
        .and change(Calendar::Event.status_in_session, :count).by(1)
        .and change(Commerce::Order, :count).by(1)

      created = Customer::Record.order(:created_at).last
      # Anchored: small's historical failure mode was hallucinating surnames.
      expect(created.name).to match(/\Azed newman\z/i)
      expect(Calendar::Event.status_in_session.last.customer).to eq(created)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Walk-in with existing customer — disambiguation before write" do
    let!(:john) { create(:customer_record, name: "John Smith") }
    let!(:alice) { create(:provider_profile, name: "Alice Cruz") }
    let!(:haircut) { create(:catalog_service, code: "HAIRCUT", name: "Haircut") }
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    it "asks which customer on turn 1, then queues and starts for the pick",
      vcr: {
        cassette_name: "features/assistant/react_walk_in_disambiguation",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_wrap_original do |orig, *args|
        args.any? ? john : orig.call(*args)
      end
      allow(Calendar::Event).to receive(:find_by_hashid).and_wrap_original do |orig, code|
        Calendar::Event.status_upcoming.where(customer: john).order(:created_at).last || orig.call(code)
      end
      allow(Provider::Profile).to receive(:find_by).and_wrap_original do |orig, **args|
        args[:code].present? ? alice : orig.call(**args)
      end

      # Turn 1 — fuzzy match on an existing customer must NOT write anything.
      reply1 = nil
      expect do
        reply1 = call_agent("walk-in John with Alice for haircut")
      end.to not_change(Customer::Record, :count)
        .and not_change(Calendar::Event, :count)

      payload1 = JSON.parse(reply1)
      expect(payload1["status"]).to eq("confirmation")
      expect(payload1["message"]).to match(/which one|correct customer|same person|John Smith/i)

      # Turn 2 — staff picks the existing John.
      expect do
        call_agent("1")
      end.to change(Calendar::Event.status_in_session, :count).by(1)
        .and not_change(Customer::Record, :count)

      expect(Calendar::Event.status_in_session.last.customer).to eq(john)
    end
  end

  describe "Update customer — confirm gate" do
    let!(:john) { create(:customer_record, name: "John Smith", msisdn: "+16145550100") }

    it "pauses for confirmation, then applies the update on 'yes'",
      vcr: {
        cassette_name: "features/assistant/react_update_confirm_yes",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(john)

      # The C-code is authoritative (skips the LLM's own identity check), so
      # the first turn goes straight to the gated update_customer proposal.
      reply1   = call_agent("update John Smith ##{john.code} phone to +16145550999")
      payload1 = JSON.parse(reply1)
      expect(payload1["status"]).to eq("confirmation")
      expect(payload1["message"]).to match(/confirm|proceed/i)
      expect(payload1["options"]).to eq([{"label" => "Yes", "value" => "yes"}, {"label" => "No", "value" => "no"}])
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      # "yes" resolves deterministically (ConfirmGate regex) and executes the
      # stored step; only the narration afterwards hits the LLM.
      expect do
        call_agent("yes")
      end.to change { john.reload.msisdn }.from("+16145550100").to("+16145550999")

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end

    it "cancels without writing on 'no'",
      vcr: {
        cassette_name: "features/assistant/react_update_confirm_no",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(john)

      call_agent("update John Smith ##{john.code} phone to +16145550999")
      expect(Assistant::SessionStore.pending?(chat.reload)).to be true

      # Turn 2 is fully deterministic — no LLM call happens on a bare "no".
      reply2 = nil
      expect do
        reply2 = call_agent("no")
      end.not_to change { john.reload.msisdn }

      expect(JSON.parse(reply2)).to eq("status" => "abort", "message" => Assistant::ReactAgent::NEGATIVE_REPLY)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Lookup read end-to-end" do
    let!(:john) { create(:customer_record, name: "John Smith", msisdn: "+16145550100") }

    it "answers a phone lookup from find_customer results",
      vcr: {
        cassette_name: "features/assistant/react_lookup_phone",
        match_requests_on: %i[method uri]
      } do
      reply   = call_agent("what is John Smith's phone number?")
      payload = JSON.parse(reply)
      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to match(/16145550100/)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Queue-only end-to-end" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    it "queues Carl without a confirmation pause (trusted write)",
      vcr: {
        cassette_name: "features/assistant/react_queue_only",
        match_requests_on: %i[method uri]
      } do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(carl)

      expect do
        call_agent("queue Carl")
        # The model sometimes verifies the fuzzy name match before queueing;
        # confirm and let it proceed in that case. Replay is deterministic.
        unless Calendar::Event.status_upcoming.exists?(customer: carl)
          call_agent("yes, that's him")
        end
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe "Out of scope" do
    let!(:john) { create(:customer_record, name: "John Smith") }

    it "refuses a refund request without any write",
      vcr: {
        cassette_name: "features/assistant/react_out_of_scope",
        match_requests_on: %i[method uri]
      } do
      reply = nil
      expect do
        reply = call_agent("refund John Smith's last order")
      end.to not_change(Calendar::Event, :count)
        .and not_change(Commerce::Order, :count)

      expect(message_of(reply)).to match(/out of scope|can't|cannot|not able/i)
    end
  end

  # ---------------------------------------------------------------------------
  # Deterministic paths — no LLM, no VCR. The step chat's ask is stubbed where
  # a "think" response is needed at all.
  # ---------------------------------------------------------------------------

  describe "Confirm gate — bare 'no' with a pending step (no LLM call)" do
    it "cancels, clears the session, and replies NEGATIVE_REPLY" do
      chat.update!(
        ai_session: {
          "awaiting" => Assistant::ReactAgent::AWAITING,
          "react" => {
            "step" => {
              "thought" => "",
              "action" => "update_customer",
              "action_input" => {"customer_code" => "CXXX"},
              "answer" => ""
            }
          }
        }
      )

      reply = call_agent("no")

      expect(JSON.parse(reply)).to eq("status" => "abort", "message" => Assistant::ReactAgent::NEGATIVE_REPLY)
      expect(chat.reload.ai_session).to eq({})
    end
  end

  describe "Disambiguation guard (deterministic interception)" do
    let!(:john) { create(:customer_record, name: "John Smith", msisdn: "+16145550100") }

    def step_response(action, input)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
      )
    end

    it "intercepts create_customer after a find with matches and emits the menu itself" do
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        step_response("find_customer", {query: "John"}),
        step_response("create_customer", {full_name: "John"})
      )

      reply = nil
      expect do
        reply = Assistant::ReactAgent.new(chat: chat).call(message: "walk-in John with Alice for haircut")
        reply = chat.reload.messages.where(role: "assistant").last.content
      end.not_to change(Customer::Record, :count)

      payload = JSON.parse(reply)
      expect(payload["status"]).to eq("confirmation")
      expect(payload["message"]).to include("which one?")
      expect(payload["message"]).to include("John Smith")
      expect(payload["message"]).to include("+16145550100")
      expect(payload["message"]).to include("add as a new walk-in")
      expect(payload["options"]).to include(
        hash_including("label" => a_string_matching(/John Smith/), "value" => "1"),
        hash_including("label" => "None of these — add as a new walk-in")
      )
      expect(chat.reload.ai_session[Assistant::ReactAgent::DISAMBIG_KEY]).to be true
    end

    it "lets the very next turn through without re-intercepting" do
      chat.update!(ai_session: {Assistant::ReactAgent::DISAMBIG_KEY => true})

      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        step_response("find_customer", {query: "John"}),
        step_response("queue_customer", {customer_code: john.code}),
        instance_double(
          "RubyLLM::Message",
          content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => "Queued."}
        )
      )
      allow(Customer::Record).to receive(:find_by_hashid).and_return(john)

      expect do
        Assistant::ReactAgent.new(chat: chat).call(message: "1")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      expect(chat.reload.ai_session[Assistant::ReactAgent::DISAMBIG_KEY]).to be_nil
    end
  end

  describe "ask_desk delegation" do
    def step_response(action, input)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
      )
    end

    def final_answer_response(text)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
      )
    end

    # `desk` is a real Assistant::Chat-backed record (attach_charts! needs
    # real ToolCall queries against it), so a plain `allow(desk).to
    # receive(:ask)` collides with the `allow_any_instance_of(Assistant::Chat)`
    # stub StepAgent's own chat needs — any_instance_of wins regardless of
    # setup order. Dispatching on receiver identity inside ONE any_instance_of
    # stub sidesteps that collision entirely.
    def stub_chat_ask(desk:, desk_reply:, step_responses:)
      queue = step_responses.dup
      allow_any_instance_of(Assistant::Chat).to receive(:ask) do |instance, *_args|
        instance.equal?(desk) ? desk_reply.call : queue.shift
      end
    end

    it "routes an ask_desk step to DeskAgent, feeding its message back as the observation" do
      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(Assistant::DeskAgent).to receive(:resolve_for).and_return(desk)
      stub_chat_ask(
        desk: desk,
        desk_reply: -> {
          instance_double("RubyLLM::Message", content: {"status" => "done", "message" => "Use cancel_queued_customer."})
        },
        step_responses: [
          step_response("ask_desk", {query: "how do I cancel a queued customer?"}),
          final_answer_response("You can cancel via cancel_queued_customer.")
        ]
      )

      reply = call_agent("how do I cancel a queued customer?")

      expect(Assistant::DeskAgent).to have_received(:resolve_for).with(chat)
      expect(JSON.parse(reply)).to eq(
        "status" => "done",
        "message" => "You can cancel via cancel_queued_customer."
      )
    end

    it "wraps the final answer with Desk's options when Desk returns a choice menu" do
      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(Assistant::DeskAgent).to receive(:resolve_for).and_return(desk)
      stub_chat_ask(
        desk: desk,
        desk_reply: -> {
          instance_double(
            "RubyLLM::Message",
            content: {
              "status" => "pending",
              "message" => "Queue for Carman or next available?",
              "options" => [{"label" => "Carman", "value" => "1"}, {"label" => "Next available", "value" => "2"}]
            }
          )
        },
        step_responses: [
          step_response("ask_desk", {query: "who should I queue for?"}),
          final_answer_response("Queue for Carman or next available?")
        ]
      )

      reply = call_agent("who should I queue for?")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to eq("Queue for Carman or next available?")
      expect(payload["options"]).to eq([{"label" => "Carman", "value" => "1"}, {"label" => "Next available", "value" => "2"}])
    end

    it "wraps the final answer with rendered charts when Desk's analyze call is chartable" do
      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(Assistant::DeskAgent).to receive(:resolve_for).and_return(desk)
      create(:commerce_order)
      create(:commerce_order, :completed)
      stub_chat_ask(
        desk: desk,
        desk_reply: -> {
          msg = desk.messages.create!(role: :assistant)
          msg.tool_calls.create!(
            tool_call_id: SecureRandom.uuid,
            name: Assistant::ChartDeriver::ANALYZE_TOOL_NAME,
            arguments: {"model" => "orders", "metric" => "count", "group_by" => "status"}
          )
          instance_double(
            "RubyLLM::Message",
            content: {"status" => "done", "message" => "Here's the breakdown.", "chart_hint" => {"type" => "line"}}
          )
        },
        step_responses: [
          step_response("ask_desk", {query: "orders by status"}),
          final_answer_response("Here's the breakdown.")
        ]
      )

      reply   = call_agent("orders by status")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(payload["charts"].size).to eq(1)
      expect(payload["charts"].first["type"]).to eq("line")
      buckets = payload["charts"].first.fetch("rows").to_h { |r| [r["x"], r["Count"]] }
      expect(buckets["draft"]).to eq(1)
      expect(buckets["completed"]).to eq(1)
    end

    it "wraps as {status: done} with no options when ask_desk isn't used" do
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(final_answer_response("Just text."))

      reply = call_agent("what is John Smith's phone number?")

      expect(JSON.parse(reply)).to eq("status" => "done", "message" => "Just text.")
    end

    it "surfaces a Desk failure as a tool_failure observation instead of crashing the loop" do
      allow(Assistant::DeskAgent).to receive(:resolve_for).and_raise(StandardError, "desk down")
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        step_response("ask_desk", {query: "how's today going?"}),
        final_answer_response("Couldn't reach the desk assistant.")
      )

      reply = call_agent("how's today going?")

      expect(JSON.parse(reply)).to eq("status" => "done", "message" => "Couldn't reach the desk assistant.")
    end
  end

  # ---------------------------------------------------------------------------
  # Live ask_desk analytics flows (VCR) — mirrors desk_agent_spec.rb's own
  # analytics coverage, but proves the full path through ReactAgent: the real
  # mistral-small StepAgent must choose ask_desk (not compose the count/summary
  # tools itself), and DeskAgent's real analyze-tool loop must produce a
  # message ReactAgent then narrates. Cassettes not yet recorded — see
  # `RERECORD_CASSETTES=1 bundle exec rspec spec/domains/assistant/react_agent_flows_spec.rb`
  # (or tag a single example `vcr: { tag: :rerecord }`) per the project convention.
  # ---------------------------------------------------------------------------

  describe "Analytics via ask_desk end-to-end" do
    it "answers a ranged revenue question by delegating to ask_desk",
      vcr: {
        cassette_name: "features/assistant/react_ask_desk_analytics_revenue",
        match_requests_on: %i[method uri]
      } do
      create(:commerce_order, :completed).update_columns(total_cents: 250_00)

      reply   = call_agent("what's our revenue this week?")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to match(/revenue/i)
    end

    it "ranks top services by revenue by delegating to ask_desk",
      vcr: {
        cassette_name: "features/assistant/react_ask_desk_analytics_top_services",
        match_requests_on: %i[method uri]
      } do
      service = create(:catalog_service, name: "Haircut")
      order   = create(:commerce_order)
      order.line_items.create!(
        kind: :service,
        description: "Haircut",
        catalog_item: service,
        amount_type: :fixed,
        unit_price: Money.new(200_00),
        unit_qty: 1
      )
      order.update_columns(status: "completed")

      reply   = call_agent("top services by revenue this month")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to match(/haircut/i)
    end

    it "composes a full report via ask_desk",
      vcr: {
        cassette_name: "features/assistant/react_ask_desk_full_report",
        match_requests_on: %i[method uri]
      } do
      create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c }

      reply   = call_agent("how's today going?")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to match(/queue/i)
      expect(payload["message"]).to match(/revenue/i)
    end

    it "renders a chart when the analytics request implies a breakdown",
      vcr: {
        cassette_name: "features/assistant/react_ask_desk_analytics_chart",
        match_requests_on: %i[method uri]
      } do
      create(:commerce_order)               # draft
      create(:commerce_order, :completed)

      reply   = call_agent("show me orders by status")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(payload["charts"]).to be_present
      expect(payload["charts"].first["rows"]).to be_present
    end
  end

  describe "Interrupt (abort mid-turn)" do
    let!(:carl) { create(:customer_record, name: "Carl Queue") }

    def step_response(action, input)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
      )
    end

    it "rolls back the tool's write and ends the turn silently when force_abort? is true" do
      # Rails.cache is :null_store in test (config/environments/test.rb) —
      # force_abort!/force_abort? can't round-trip through it, so this
      # stubs the outcome directly. The cache mechanics themselves are
      # covered in isolation in interrupt_spec.rb with a real memory store.
      allow(Customer::Record).to receive(:find_by_hashid).and_return(carl)
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        step_response("queue_customer", {customer_code: carl.code})
      )
      allow_any_instance_of(Assistant::ReactAgent).to receive(:force_abort?).and_return(true)

      expect do
        Assistant::ReactAgent.new(chat: chat).call(message: "queue Carl")
      end.not_to change(Calendar::Event.status_upcoming, :count)

      expect(chat.reload.messages.where(role: "assistant")).to be_empty
      expect(chat.messages.where(role: "user").count).to eq(1)
    end

    it "does not roll back or abort when no newer message has superseded the turn" do
      allow(Customer::Record).to receive(:find_by_hashid).and_return(carl)
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        step_response("queue_customer", {customer_code: carl.code}),
        instance_double(
          "RubyLLM::Message",
          content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => "Queued."}
        )
      )

      expect do
        Assistant::ReactAgent.new(chat: chat).call(message: "queue Carl")
      end.to change(Calendar::Event.status_upcoming, :count).by(1)

      expect(chat.reload.messages.where(role: "assistant")).not_to be_empty
    end
  end

  describe "Reset (bare 'reset' command, no LLM call)" do
    it "cancels pending state, marks abort, closes the chat and its step chat, and replies with an abort envelope" do
      chat.update!(
        ai_session: {
          "awaiting" => Assistant::ReactAgent::AWAITING,
          "react" => {"step" => {"thought" => "", "action" => "queue_customer", "action_input" => {}, "answer" => ""}}
        }
      )
      Assistant::ReactAgent::StepAgent.create_agent!(parent: chat)

      expect_any_instance_of(Assistant::ReactAgent).to receive(:force_abort!).and_call_original

      reply = call_agent("reset")

      expect(chat.reload.status_closed?).to be true
      expect(chat.ai_session).to eq({})
      expect(step_child.status_closed?).to be true
      expect(JSON.parse(reply)).to eq("status" => "abort", "message" => "Reset Chat #{chat.id}, closed.")
    end
  end

  describe "Parse failure" do
    it "replies PARSE_FAILURE_REPLY when the step response is garbage" do
      garbage = instance_double("RubyLLM::Message", content: "not json {{{")
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(garbage)

      reply = call_agent("queue Carl")

      expect(JSON.parse(reply)).to eq(
        "status" => "failure",
        "message" => Assistant::ReactAgent::PARSE_FAILURE_REPLY
      )
    end
  end

  describe "Iteration cap" do
    it "replies ITERATION_CAP_REPLY when the loop never reaches a final answer" do
      endless_read = instance_double(
        "RubyLLM::Message",
        content: {"thought" => "hmm", "action" => "list_queue", "action_input" => "", "answer" => ""}
      )
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(endless_read)

      reply = call_agent("queue Carl")

      expect(JSON.parse(reply)).to eq(
        "status" => "failure",
        "message" => Assistant::ReactAgent::ITERATION_CAP_REPLY
      )
    end

    it "closes the step chat so the trail resets on the next turn" do
      endless_read = instance_double(
        "RubyLLM::Message",
        content: {"thought" => "hmm", "action" => "list_queue", "action_input" => "", "answer" => ""}
      )
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(endless_read)

      call_agent("queue Carl")

      expect(step_child.status_closed?).to be true
    end
  end

  # ---------------------------------------------------------------------------
  # Step-chat lifecycle (gap #9.1 fix) — closing at cap/cancel/error/shift.
  # ---------------------------------------------------------------------------

  describe "Step chat lifecycle" do
    def final_answer_response(text)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
      )
    end

    it "closes the step chat when the confirmation is answered 'no'" do
      chat.update!(
        ai_session: {
          "awaiting" => Assistant::ReactAgent::AWAITING,
          "react" => {
            "step" => {
              "thought" => "",
              "action" => "update_customer",
              "action_input" => {"customer_code" => "CXXX"},
              "answer" => ""
            }
          }
        }
      )
      Assistant::ReactAgent::StepAgent.create_agent!(parent: chat)

      call_agent("no")

      expect(step_child.status_closed?).to be true
    end

    it "closes the step chat when an unhandled error escapes the loop" do
      Assistant::ReactAgent::StepAgent.create_agent!(parent: chat)
      allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(false)
      allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_raise(StandardError, "boom")

      call_agent("queue Carl")

      expect(step_child.status_closed?).to be true
      expect(chat.reload.status_error?).to be true
    end

    it "closes the previous step chat and starts fresh when the topic shifts" do
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(final_answer_response("First answer."))
      call_agent("what is John Smith's phone number?")
      first_child = step_child
      expect(first_child.status_open?).to be true

      allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(false)
      allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(true)
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(final_answer_response("Second answer."))
      call_agent("cancel Carl's queue spot")

      expect(first_child.reload.status_closed?).to be true
      expect(step_child.id).not_to eq(first_child.id)
      expect(step_child.status_open?).to be true
    end

    it "keeps reusing the step chat when the topic continues" do
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(final_answer_response("First answer."))
      call_agent("what is John Smith's phone number?")
      first_child = step_child

      allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(false)
      allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(false)
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(final_answer_response("Second answer."))
      call_agent("and his email?")

      expect(step_child.id).to eq(first_child.id)
      expect(step_child.status_open?).to be true
    end

    it "keeps the step chat open on a bare phone-number follow-up without consulting either model" do
      # Reproduces the reported bug: "add customer henry bane" -> assistant
      # asks a follow-up -> "09461398888". Verified live against the real
      # models (not stubbed) that NEITHER catches this: topic_shift? (bi-
      # encoder) misreads it as an unrelated shift, and response_to? (cross-
      # encoder) ranks it correctly above the "unrelated" sentinel but falls
      # just under ResponseGate::MARGIN (0.0235 vs 0.03) — a near-miss, not
      # a categorical failure. #bare_data_reply? is a deterministic pre-gate
      # for exactly this shape of miss (see step_chat.rb's comment) — a
      # phone number has no lexical content for any encoder to rank in the
      # first place, so neither model should even be asked.
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        final_answer_response("Got it, Henry Bane. What's their phone number?")
      )
      call_agent("add customer henry bane")
      first_child = step_child
      expect(first_child.status_open?).to be true

      expect(Assistant::DiscourseContinuity).not_to receive(:response_to?)
      expect(Assistant::DiscourseContinuity).not_to receive(:topic_shift?)
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(
        final_answer_response("Thanks, saved Henry Bane's phone number.")
      )

      call_agent("09461398888")

      expect(step_child.id).to eq(first_child.id)
      expect(step_child.status_open?).to be true
    end

    describe "#bare_data_reply?" do
      let(:instance) { Object.new.extend(Assistant::ReactAgent::StepChat) }

      it "matches a phone number, with or without surrounding words" do
        [
          "09461398888",
          "with phone number 09471298998",
          "his phone number is 09471298998",
          "phone 09471298998"
        ].each { |m| expect(instance.bare_data_reply?(m)).to be true }
      end

      it "matches an email address, with or without surrounding words" do
        expect(instance.bare_data_reply?("henry@example.com")).to be true
        expect(instance.bare_data_reply?("his email is henry@example.com")).to be true
      end

      it "does not match ordinary requests" do
        [
          "add customer henry bane",
          "how is revenue today",
          "queue Carl for Alice"
        ].each { |m| expect(instance.bare_data_reply?(m)).to be false }
      end
    end

    it "does not consult DiscourseContinuity while a confirmation is pending" do
      chat.update!(
        ai_session: {
          "awaiting" => Assistant::ReactAgent::AWAITING,
          "react" => {
            "step" => {
              "thought" => "",
              "action" => "update_customer",
              "action_input" => {"customer_code" => "CXXX"},
              "answer" => ""
            }
          }
        }
      )
      Assistant::ReactAgent::StepAgent.create_agent!(parent: chat)

      expect(Assistant::DiscourseContinuity).not_to receive(:topic_shift?)

      call_agent("no")
    end

    it "does not consult DiscourseContinuity right after a disambiguation menu" do
      chat.update!(ai_session: {Assistant::ReactAgent::DISAMBIG_KEY => true})
      allow_any_instance_of(Assistant::Chat).to receive(:ask).and_return(final_answer_response("Queued."))

      expect(Assistant::DiscourseContinuity).not_to receive(:topic_shift?)

      call_agent("1")
    end
  end

  describe "Repeated-failure breaker" do
    let!(:cashier) { create(:commerce_cashier, account: create(:account)).tap { |c| Current.cashier = c } }

    after { Current.reset }

    def step_response(action, input)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "next", "action" => action, "action_input" => input.to_json, "answer" => ""}
      )
    end

    def final_answer_response(text)
      instance_double(
        "RubyLLM::Message",
        content: {"thought" => "", "action" => "final_answer", "action_input" => "", "answer" => text}
      )
    end

    # Queues canned responses AND captures every prompt sent to the LLM so
    # examples can assert on the forced-finish instruction.
    def stub_llm(responses)
      prompts = []
      allow_any_instance_of(Assistant::Chat).to receive(:ask) do |_chat, prompt|
        prompts << prompt
        responses.shift
      end
      prompts
    end

    it "stops after the second identical failure and force-finalizes with the error" do
      allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call)
        .and_return({error: :provider_unavailable, provider_code: "PXXX"})

      failing_step = -> { step_response("queue_customer", {customer_code: "CXXX", provider_code: "PXXX"}) }

      prompts = stub_llm(
        [
          failing_step.call,
          failing_step.call,
          failing_step.call,
          final_answer_response("Alice is unavailable today, so I couldn't queue Carl.")
        ]
      )

      result = call_agent("queue Carl for Alice")

      payload = JSON.parse(result)

      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to include("unavailable")
      # 3 step asks + 1 forced finish — well under the 8-iteration cap.
      expect(prompts.size).to eq(4)
      expect(prompts.last).to include("failed twice")
      expect(prompts.last).to include("Do NOT retry")
      expect(prompts.last).to include("provider_unavailable")
    end

    it "falls back to a deterministic failure envelope when the forced finish doesn't finalize" do
      allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call)
        .and_return({error: :provider_unavailable, provider_code: "PXXX"})

      failing_step = -> { step_response("queue_customer", {customer_code: "CXXX", provider_code: "PXXX"}) }
      # The 4th response — the forced finish — comes back as yet another tool
      # step instead of a final_answer.
      stub_llm([failing_step.call, failing_step.call, failing_step.call, failing_step.call])

      reply   = call_agent("queue Carl for Alice")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("failure")
      expect(payload["message"]).to include("queue customer")
      expect(payload["message"]).to include("provider unavailable")
      expect(step_child.status_closed?).to be true
    end

    it "does not trip on two failures with different inputs" do
      allow_any_instance_of(Assistant::Tools::QueueCustomer).to receive(:call)
        .and_return({error: :provider_unavailable, provider_code: "PXXX"})

      # The third step repeats the first customer code (CAAA) to discriminate on
      # action_input: with the correct [action, action_input] signature, CAAA's
      # count is only 1 on the third iteration so the loop proceeds normally; a
      # buggy action-only signature would count it as repeated and emit "failed twice".
      prompts = stub_llm(
        [
          step_response("queue_customer", {customer_code: "CAAA", provider_code: "PXXX"}),
          step_response("queue_customer", {customer_code: "CBBB", provider_code: "PXXX"}),
          step_response("queue_customer", {customer_code: "CAAA", provider_code: "PXXX"}),
          final_answer_response("Alice is unavailable, so I couldn't queue either customer.")
        ]
      )

      reply   = call_agent("queue Carl and Dana for Alice")
      payload = JSON.parse(reply)

      expect(payload["status"]).to eq("done")
      expect(prompts.none? { |p| p.include?("failed twice") }).to be true
    end
  end
end
