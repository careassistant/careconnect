# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReactAgent delegate plugin surface" do
  let(:chat) { create(:assistant_chat) }

  def call_agent(message)
    Assistant::ReactAgent.new(chat: chat).call(message: message)
    chat.reload.messages.where(role: "assistant").last.content
  end

  # ---------------------------------------------------------------------
  # Deterministic harness for recursive delegates (mirrors the flows
  # spec's conventions). ONE any_instance stub serves every chat level —
  # parent and nested step chats interleave their asks deterministically.
  # ---------------------------------------------------------------------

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

  # Returns the array of prompts asked so far (grows as the loop runs).
  def stub_asks(*responses)
    queue   = responses.flatten
    prompts = []
    allow_any_instance_of(Assistant::Chat).to receive(:ask) do |_instance, prompt|
      prompts << prompt
      queue.shift
    end
    prompts
  end

  def fake_tool_class(write: false, &body)
    Class.new(Assistant::Tools::Base) do
      define_singleton_method(:write?) { write }
      define_method(:call, &body)
    end
  end

  # A ReactAgent subclass with a scoped toolbox, registered under `name`
  # so Chat#agent (a class-name string column) round-trips.
  def fake_agent_class(name, toolbox:)
    klass = Class.new(Assistant::ReactAgent)
    klass.const_set(:DESCRIPTION, "Fake specialist. Arguments: query: string.")
    klass.define_singleton_method(:toolbox) { toolbox }
    klass.define_singleton_method(:delegates) { {} }
    stub_const(name, klass)
    klass
  end

  def last_payload
    JSON.parse(chat.reload.messages.where(role: "assistant").last.content)
  end

  describe "DELEGATES registry" do
    it "is frozen" do
      expect(Assistant::ReactAgent::DELEGATES).to be_frozen
    end

    it "stores each entry as a class-name string, not a bare class reference" do
      expect(Assistant::ReactAgent::DELEGATES).to eq(
        ask_desk: "Assistant::ReactAgent::Delegates::Desk",
        ask_booking: "Assistant::BookingAgent"
      )
    end

    describe ".delegates" do
      it "constantizes ask_desk to the Desk delegate" do
        expect(Assistant::ReactAgent.delegates[:ask_desk]).to eq(Assistant::ReactAgent::Delegates::Desk)
      end

      it "constantizes ask_booking to Assistant::BookingAgent" do
        expect(Assistant::ReactAgent.delegates[:ask_booking]).to eq(Assistant::BookingAgent)
      end
    end
  end

  describe "ask_booking prompt wiring" do
    it "renders a ### ask_booking section from BookingAgent's DESCRIPTION" do
      section = Assistant::ReactAgent::Prompt.delegate_descriptions

      expect(section).to include("### ask_booking")
      expect(section).to include("Delegate to the booking specialist")
    end

    it "carries BookingAgent's worked example in the root prompt" do
      expect(Assistant::ReactAgent::Prompt.build).to include("ask_booking")
        .and include("A future date, not today's queue")
    end
  end

  describe "Prompt.delegate_descriptions" do
    it "renders one '### <name>' section per registry entry from its DESCRIPTION" do
      section = Assistant::ReactAgent::Prompt.delegate_descriptions

      expect(section).to start_with("### ask_desk\n")
      expect(section).to include("Delegate to the read-only desk assistant")
      expect(section).to include("Arguments: query: string — the question, in natural language.")
    end

    it "keeps the built prompt carrying the generated section" do
      expect(Assistant::ReactAgent::Prompt.build)
        .to include(Assistant::ReactAgent::Prompt.delegate_descriptions)
    end
  end

  describe "Delegates::Base contract" do
    it "exposes DESCRIPTION via .description" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)
      klass.const_set(:DESCRIPTION, "Does things. Arguments: query: string.")

      expect(klass.description).to eq("Does things. Arguments: query: string.")
    end

    it "raises NotImplementedError from Base#call" do
      base = Assistant::ReactAgent::Delegates::Base.new(chat: build(:assistant_chat))

      expect { base.call({}) }.to raise_error(NotImplementedError)
    end
  end

  describe "generic delegate passback" do
    it "surfaces an arbitrary extra key from a Base delegate's reply on the final envelope, untouched" do
      fake_delegate = Class.new(Assistant::ReactAgent::Delegates::Base) do
        const_set(:DESCRIPTION, "Fake delegate. Arguments: query: string.")
        define_method(:call) { |_action_input| {message: "Handled.", status: "done", table: [{"row" => 1}]} }
      end
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_delegate})

      stub_asks(
        step_response("ask_fake", {query: "anything"}),
        final_answer_response("All set.")
      )

      reply = JSON.parse(call_agent("anything"))

      expect(reply).to eq("status" => "done", "message" => "All set.", "table" => [{"row" => 1}])
    end

    it "surfaces an arbitrary extra key from a recursive agent delegate's finished reply, untouched" do
      fake_agent = fake_agent_class("FakeGenericExtras", toolbox: {})
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_agent})
      allow_any_instance_of(Assistant::ReactAgent).to receive(:delegate_call).and_wrap_original do |original, message|
        original.call(message).merge("table" => [{"row" => 1}])
      end

      stub_asks(
        step_response("ask_fake", {query: "anything"}),
        final_answer_response("Handled."),
        final_answer_response("All set.")
      )

      reply = JSON.parse(call_agent("anything"))

      expect(reply).to eq("status" => "done", "message" => "All set.", "table" => [{"row" => 1}])
    end

    it "does not surface a blank-but-present extra key (matches old .present? filtering)" do
      fake_delegate = Class.new(Assistant::ReactAgent::Delegates::Base) do
        const_set(:DESCRIPTION, "Fake delegate. Arguments: query: string.")
        define_method(:call) { |_action_input| {message: "Handled.", status: "done", options: []} }
      end
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_delegate})

      stub_asks(
        step_response("ask_fake", {query: "anything"}),
        final_answer_response("All set.")
      )

      reply = JSON.parse(call_agent("anything"))

      expect(reply).to eq("status" => "done", "message" => "All set.")
    end
  end

  describe "Delegates::Base elicitation" do
    it "returns nil when the subclass defines no ELICITATION constant" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)

      expect(klass.elicitation).to be_nil
    end

    it "exposes ELICITATION via .elicitation when the subclass defines one" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)
      klass.const_set(:ELICITATION, "Example — does a thing.")

      expect(klass.elicitation).to eq("Example — does a thing.")
    end
  end

  describe "Prompt.delegate_elicitations" do
    it "renders Desk's own worked example" do
      expect(Assistant::ReactAgent::Prompt.delegate_elicitations)
        .to include("Example — delegating an open-ended analytics question")
        .and include("ask_desk")
    end

    it "skips a delegate that defines no ELICITATION and keeps the one that does" do
      with_example = Class.new(Assistant::ReactAgent::Delegates::Base) { const_set(:ELICITATION, "Example — first.") }
      without_one  = Class.new(Assistant::ReactAgent::Delegates::Base)
      registry     = {ask_a: with_example, ask_b: without_one}

      expect(Assistant::ReactAgent::Prompt.delegate_elicitations(registry)).to eq("Example — first.")
    end

    it "joins multiple delegates' examples with a blank line" do
      first    = Class.new(Assistant::ReactAgent::Delegates::Base) { const_set(:ELICITATION, "Example — first.") }
      second   = Class.new(Assistant::ReactAgent::Delegates::Base) { const_set(:ELICITATION, "Example — second.") }
      registry = {ask_a: first, ask_b: second}

      expect(Assistant::ReactAgent::Prompt.delegate_elicitations(registry)).to eq("Example — first.\n\nExample — second.")
    end
  end

  describe "Prompt.build worked examples" do
    it "includes the worked-examples section with the delegate elicitations and the 5 generic exemplars" do
      built = Assistant::ReactAgent::Prompt.build

      expect(built).to include("## Worked examples")
      expect(built).to include(Assistant::ReactAgent::Prompt.delegate_elicitations)
      expect(built).to include("a write completing vs. being cancelled")
      expect(built).to include("an O-code is always an order, never a customer")
      expect(built).to include("ambiguous match, stop and ask instead of guessing")
      expect(built).to include("an error observation is not a signal to retry")
      expect(built).to include("an Observation is just your next prompt")
    end

    it "trims the prose the new examples make redundant" do
      built = Assistant::ReactAgent::Prompt.build

      expect(built).not_to include("CRITICAL — O codes vs C codes")
      expect(built).to include("Confirmation is handled deterministically outside your reasoning")
      expect(built).to include("(see worked example)")
    end
  end

  describe "subclass configuration" do
    it "derives actions from the subclass's own toolbox and delegates" do
      subclass = Class.new(Assistant::ReactAgent)
      subclass.define_singleton_method(:toolbox) { {fake_tool: Assistant::Tools::ListQueue} }
      subclass.define_singleton_method(:delegates) { {} }

      expect(subclass.actions).to eq(%w[fake_tool final_answer])
    end

    it "keeps the root agent's action list in sync with its registered delegates" do
      expect(Assistant::ReactAgent.actions)
        .to eq(Assistant::ReactAgent::TOOLBOX.keys.map(&:to_s) + %w[ask_desk ask_booking final_answer])
    end
  end

  describe "recursive agent delegates" do
    let(:lookups) { [] }
    let(:read_tool) do
      log = lookups
      fake_tool_class do |args|
        log << args
        {found: "C1", name: "Bob"}
      end
    end
    let(:fake_agent) { fake_agent_class("FakeSpecialist", toolbox: {fake_lookup: read_tool}) }

    before do
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake_agent})
    end

    it "runs the delegate loop on a nested child chat and feeds its answer back as the observation" do
      prompts = stub_asks(
        step_response("ask_fake", {query: "who is Bob?"}),      # parent think
        step_response("fake_lookup", {"q" => "Bob"}),           # delegate think
        final_answer_response("Bob is C1."),                    # delegate finishes
        final_answer_response("Found him: Bob (C1).")           # parent finishes
      )

      reply = call_agent("who is Bob?")

      expect(JSON.parse(reply)).to eq("status" => "done", "message" => "Found him: Bob (C1).")
      expect(lookups).to eq([{"q" => "Bob"}])
      # The delegate's finished envelope came back as the parent's Observation.
      expect(prompts.last).to include("Bob is C1.").and include("Observation:")

      delegate_chat = chat.reload.children.find_by(agent: "FakeSpecialist")
      expect(delegate_chat).to be_present
      expect(delegate_chat.children.where(agent: "Assistant::ReactAgent::StepAgent")).to be_present
    end

    it "reuses the open delegate chat across turns" do
      stub_asks(
        step_response("ask_fake", {query: "who is Bob?"}),
        step_response("fake_lookup", {"q" => "Bob"}),
        final_answer_response("Bob is C1."),
        final_answer_response("Found him."),
        step_response("ask_fake", {query: "and his email?"}),
        final_answer_response("bob@x.test"),
        final_answer_response("It's bob@x.test.")
      )
      allow(Assistant::DiscourseContinuity).to receive(:topic_shift?).and_return(false)
      allow(Assistant::DiscourseContinuity).to receive(:response_to?).and_return(true)

      call_agent("who is Bob?")
      first_delegate = chat.reload.children.find_by(agent: "FakeSpecialist")
      call_agent("and his email?")

      expect(chat.reload.children.where(agent: "FakeSpecialist").count).to eq(1)
      expect(chat.children.find_by(agent: "FakeSpecialist").id).to eq(first_delegate.id)
    end

    it "refuses delegation past MAX_DEPTH with a max_depth_reached observation" do
      delegate_chat = chat.children.create!(agent: "FakeSpecialist") do |c|
        c.assume_model_exists = true
        c.model               = Assistant::ReactAgent::MODEL
        c.provider            = Assistant::ReactAgent::PROVIDER
      end
      fake_agent.define_singleton_method(:delegates) { {ask_fake: self} }
      agent         = fake_agent.new(chat: delegate_chat, depth: Assistant::ReactAgent::MAX_DEPTH, root_chat: chat)

      prompts = stub_asks(
        step_response("ask_fake", {query: "go deeper"}),
        final_answer_response("Handled it myself.")
      )

      reply = agent.delegate_call("go deeper")

      expect(reply).to eq("status" => "done", "message" => "Handled it myself.")
      expect(prompts.last).to include("max_depth_reached")
        .and include("Delegation limit reached — answer with your own tools.")
      # No deeper container was created under the depth-limited agent's chat.
      expect(delegate_chat.children.where(agent: "FakeSpecialist")).to be_empty
    end

    it "trips the parent's FailureBreaker on repeated identical failing agent-delegate calls" do
      failing_agent = fake_agent_class("FakeFailingAgent", toolbox: {})
      allow_any_instance_of(failing_agent).to receive(:delegate_call).and_return(
        {"status" => "failure", "error" => "busted", "message" => "backend down"}
      )
      stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: failing_agent})

      prompts = stub_asks(
        step_response("ask_fake", {query: "look up x"}),
        step_response("ask_fake", {query: "look up x"}),
        step_response("ask_fake", {query: "look up x"}),
        final_answer_response("The lookup backend is down.")
      )

      reply = JSON.parse(call_agent("look up x"))

      expect(reply).to eq("status" => "done", "message" => "The lookup backend is down.")
      # Discriminates the fix from the bug it closes: with a string-keyed
      # observation, FailureBreaker#record_step_failure never records
      # against it, so break_repeated_failure's forced-finish think call
      # (the one that carries this narration) never happens — the 4th
      # queued response would instead be consumed as an ordinary 4th
      # iteration, landing on the same final reply text by coincidence.
      expect(prompts.last).to include("This exact action has now failed twice")
        .and include("Do NOT retry it")
    end

    describe "write confirmation bubbling" do
      let(:bookings) { [] }
      let(:write_tool) do
        log = bookings
        fake_tool_class(write: true) do |args|
          log << args
          {booked: args["customer_code"]}
        end
      end
      let(:fake_agent) { fake_agent_class("FakeBooking", toolbox: {fake_book: write_tool}) }

      it "bubbles the delegate's confirm-gate ask to staff and executes on 'yes'" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),            # parent think
          step_response("fake_book", {"customer_code" => "CAAA"}),   # delegate think → gated
          final_answer_response("Booked CAAA."),                     # delegate resumes after yes
          final_answer_response("All booked.")                       # parent finishes
        )

        # Turn 1 — the delegate's own gate fires; staff sees ONE yes/no ask.
        reply1        = JSON.parse(call_agent("book Bob"))
        expect(reply1["status"]).to eq("confirmation")
        expect(reply1["message"]).to match(/confirm.*fake book.*CAAA/i)
        expect(reply1["options"]).to eq([{"label" => "Yes", "value" => "yes"}, {"label" => "No", "value" => "no"}])
        expect(bookings).to be_empty
        expect(chat.reload.ai_session).to eq(
          "awaiting" => "react_confirm", "react" => {"delegate" => "ask_fake"}
        )
        delegate_chat = chat.children.find_by(agent: "FakeBooking")
        expect(delegate_chat.ai_session["awaiting"]).to eq("react_confirm")

        # Turn 2 — 'yes' routes down; the delegate executes and its answer
        # feeds the parent loop.
        reply2 = JSON.parse(call_agent("yes"))
        expect(bookings).to eq([{"customer_code" => "CAAA"}])
        expect(reply2).to eq("status" => "done", "message" => "All booked.")
        expect(chat.reload.ai_session).to eq({})
      end

      it "routes 'no' down: the delegate cancels and nothing is written" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),
          step_response("fake_book", {"customer_code" => "CAAA"}),
          final_answer_response("Okay, no booking then.")            # parent narrates the abort observation
        )

        call_agent("book Bob")
        reply = JSON.parse(call_agent("no"))

        expect(bookings).to be_empty
        expect(reply["status"]).to eq("done")
        expect(reply["message"]).to eq("Okay, no booking then.")
      end

      it "treats a non-yes/no answer to a gate ask as a fresh request and drops the delegate chain" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),
          step_response("fake_book", {"customer_code" => "CAAA"}),
          final_answer_response("Sure — the queue is empty.")        # parent handles the new request
        )

        call_agent("book Bob")
        delegate_chat = chat.reload.children.find_by(agent: "FakeBooking")
        reply         = JSON.parse(call_agent("actually, what's in the queue?"))

        expect(bookings).to be_empty
        expect(delegate_chat.reload.status_closed?).to be true
        expect(reply).to eq("status" => "done", "message" => "Sure — the queue is empty.")
      end

      it "forwards a menu pick when the delegate bubbled a non-gate confirmation (disambiguation-style)" do
        # A delegate can bubble a :confirmation that is NOT a confirm-gate
        # ask (its chat has no pending state) — e.g. its disambiguation
        # guard's menu. Producing that state deterministically through the
        # guard needs a full find_customer fixture dance, so this test
        # injects the menu reply at the delegate_call seam instead: turn 1
        # returns a canned menu envelope; turn 2 exercises the REAL routing
        # (delegate not gate-pending → forward the pick).
        allow_any_instance_of(Assistant::ReactAgent).to receive(:delegate_call).and_wrap_original do |original, message|
          if message == "which Bob?"
            {
              "status" => "confirmation",
              "message" => "Which one?\n1. Bob A\n2. Bob B",
              "options" => [{"label" => "Bob A", "value" => "1"}, {"label" => "Bob B", "value" => "2"}]
            }
          else
            original.call(message)
          end
        end
        stub_asks(
          step_response("ask_fake", {query: "which Bob?"}),          # parent think → delegate bubbles menu
          step_response("fake_book", {"customer_code" => "CAAA"}),   # delegate think on forwarded "1" → gated
          final_answer_response("unused")
        )

        reply1 = JSON.parse(call_agent("book Bob"))
        expect(reply1["status"]).to eq("confirmation")
        expect(reply1["options"].map { |o| o["label"] }).to eq(["Bob A", "Bob B"])

        # "1" is neither yes nor no, but the delegate is NOT gate-pending —
        # so it is forwarded as a plain continuation, and the delegate's
        # next reply (a real gate ask this time) bubbles again.
        reply2 = JSON.parse(call_agent("1"))
        expect(reply2["status"]).to eq("confirmation")
        expect(reply2["message"]).to match(/confirm.*fake book/i)
        expect(chat.reload.ai_session["react"]).to eq("delegate" => "ask_fake")
      end

      it "carries options/charts through when the delegate finishes with them right after approval" do
        stub_asks(
          step_response("ask_fake", {query: "book Bob"}),          # parent think
          step_response("fake_book", {"customer_code" => "CAAA"}), # delegate think → gated
          final_answer_response("Booked CAAA."),                   # delegate resumes after yes
          final_answer_response("All booked.")                     # parent finishes
        )
        call_agent("book Bob")

        allow_any_instance_of(Assistant::ReactAgent).to receive(:delegate_call).and_wrap_original do |original, message|
          original.call(message).merge(
            "options" => [{"label" => "Add another", "value" => "1"}],
            "charts" => [{"type" => "bar"}]
          )
        end

        reply = JSON.parse(call_agent("yes"))

        expect(bookings).to eq([{"customer_code" => "CAAA"}])
        expect(reply["status"]).to eq("done")
        expect(reply["options"]).to eq([{"label" => "Add another", "value" => "1"}])
        expect(reply["charts"]).to eq([{"type" => "bar"}])
      end
    end

    describe "cross-cutting guarantees" do
      # Rails.cache is :null_store in test (config/environments/test.rb) —
      # force_abort!/force_abort? can't round-trip through it there. Swap in
      # a real in-memory store just for this describe, same convention as
      # interrupt_spec.rb.
      around do |example|
        original    = Rails.cache
        Rails.cache = ActiveSupport::Cache::MemoryStore.new
        example.run
        Rails.cache = original
      end

      it "rolls back a delegate's in-flight write when the ROOT chat is aborted mid-tree" do
        root_key   = chat.to_gid(abort: :react_agent).to_param
        write_tool = fake_tool_class(write: true) do |_args|
          created = Customer::Record.create!(name: "rollback probe")
          Rails.cache.write(root_key, Time.current.to_f, expires_in: 30.minutes)
          {booked: created.id}
        end
        fake       = fake_agent_class("FakeAborting", toolbox: {fake_book: write_tool})
        stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake})

        stub_asks(
          step_response("ask_fake", {query: "book it"}),
          step_response("fake_book", {"customer_code" => "CAAA"})
        )
        chat.update!(
          ai_session: {
            "awaiting" => "react_confirm", "react" => {"delegate" => "ask_fake"}
          }
        )
        delegate_chat = chat.children.create!(agent: "FakeAborting") do |c|
          c.assume_model_exists = true
          c.model               = Assistant::ReactAgent::MODEL
          c.provider            = Assistant::ReactAgent::PROVIDER
        end
        delegate_chat.update!(
          ai_session: {
            "awaiting" => "react_confirm",
            "react" => {
              "step" => {
                "thought" => "",
                "action" => "fake_book",
                "action_input" => {"customer_code" => "CAAA"},
                "answer" => ""
              }
            }
          }
        )

        # Approving executes the delegate's write inside its transaction; the
        # abort signal (written on the ROOT key during the write) is seen by
        # the delegate's post-write check → AbortError → rollback → silent.
        # (Not using the shared call_agent helper — it reads the last
        # assistant message's content, which is nil for a silently-aborted
        # turn.)
        expect do
          Assistant::ReactAgent.new(chat: chat).call(message: "yes")
        end.not_to change(Customer::Record, :count)

        # 'yes' + no assistant reply for it — the turn ended silently.
        expect(chat.reload.messages.where(role: "user").last.content).to eq("yes")
        expect(chat.messages.where(role: "assistant")).to be_empty
      ensure
        Rails.cache.delete(chat.to_gid(abort: :react_agent).to_param)
      end

      it "trips the FailureBreaker inside a delegate and surfaces its fallback to the parent" do
        failing_tool = fake_tool_class { |_args| {error: :busted, message: "backend down"} }
        fake         = fake_agent_class("FakeFailing", toolbox: {fake_lookup: failing_tool})
        stub_const("Assistant::ReactAgent::DELEGATES", {ask_fake: fake})

        garbage = instance_double("RubyLLM::Message", content: "not json {{{")
        prompts = stub_asks(
          step_response("ask_fake", {query: "look up"}),         # parent think
          step_response("fake_lookup", {"q" => "x"}),            # delegate fail 1
          step_response("fake_lookup", {"q" => "x"}),            # delegate fail 2
          step_response("fake_lookup", {"q" => "x"}),            # delegate 3rd identical → breaker
          garbage,                                               # delegate forced-finish attempt fails
          final_answer_response("The lookup backend is down.")   # parent narrates
        )

        reply = JSON.parse(call_agent("look up x"))

        expect(reply["status"]).to eq("done")
        expect(reply["message"]).to eq("The lookup backend is down.")
        # Discriminates the breaker actually tripping INSIDE the delegate's
        # own loop from it never tripping at all: without this, the
        # delegate's 3rd identical fake_lookup step would just run act()
        # again (a coincidental 3rd failure), its next think() would still
        # consume the same `garbage` stub (a JSON parse failure, unrelated
        # to the breaker) and return the same PARSE_FAILURE_REPLY-shaped
        # envelope, and the parent's final think() would still land on the
        # same canned final_answer_response above — identical reply either
        # way. Only a genuine break_repeated_failure call sends this text.
        expect(prompts).to include(a_string_including("This exact action has now failed twice"))
      end
    end
  end
end
