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
    it "maps ask_desk to the Desk delegate" do
      expect(Assistant::ReactAgent::DELEGATES).to eq(ask_desk: Assistant::ReactAgent::Delegates::Desk)
    end

    it "is frozen" do
      expect(Assistant::ReactAgent::DELEGATES).to be_frozen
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

  describe "subclass configuration" do
    it "derives actions from the subclass's own toolbox and delegates" do
      subclass = Class.new(Assistant::ReactAgent)
      subclass.define_singleton_method(:toolbox) { {fake_tool: Assistant::Tools::ListQueue} }
      subclass.define_singleton_method(:delegates) { {} }

      expect(subclass.actions).to eq(%w[fake_tool final_answer])
    end

    it "keeps the root agent's action list unchanged" do
      expect(Assistant::ReactAgent.actions)
        .to eq(Assistant::ReactAgent::TOOLBOX.keys.map(&:to_s) + %w[ask_desk final_answer])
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
  end
end
