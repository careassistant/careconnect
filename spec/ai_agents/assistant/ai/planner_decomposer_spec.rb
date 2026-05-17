# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::PlannerDecomposer do
  describe ".decompose (VCR — record inline)" do
    it "splits a queue-then-walk-in message into two tasks",
       vcr: { cassette_name: "assistant/ai/planner_decomposer/queue_and_walk_in" } do
      message = "queue Juan and start Maria's haircut session with John"
      intents = %i[queue_customer walk_in_session]

      tasks = described_class.decompose(message, intents)

      expect(tasks.size).to eq(2)

      queue = tasks.find { |t| t[:agent] == :queue_customer }
      walk  = tasks.find { |t| t[:agent] == :walk_in_session }

      expect(queue).to be_present
      expect(walk).to  be_present

      expect(queue[:params][:customer_name].to_s.downcase).to include("juan")
      expect(walk[:params][:customer_name].to_s.downcase).to include("maria")
      expect(walk[:params][:provider_name].to_s.downcase).to include("john")
    end
  end

  describe ".decompose — input validation" do
    it "drops unknown agent names from the LLM output" do
      chat_double = instance_double(RubyLLM::Chat)
      response    = instance_double(RubyLLM::Message,
        content: { tasks: [
          { agent: "walk_in_session", params: { customer_name: "Juan" } },
          { agent: "unknown_intent",  params: {} }
        ] }.to_json)

      allow(RubyLLM).to receive(:chat).and_return(chat_double)
      allow(chat_double).to receive(:with_instructions).and_return(chat_double)
      allow(chat_double).to receive(:with_schema).and_return(chat_double)
      allow(chat_double).to receive(:ask).and_return(response)

      tasks = described_class.decompose("anything", %i[walk_in_session])
      expect(tasks.map { |t| t[:agent] }).to eq([:walk_in_session])
    end

    it "returns [] when JSON parse fails" do
      chat_double = instance_double(RubyLLM::Chat)
      response    = instance_double(RubyLLM::Message, content: "not json at all")

      allow(RubyLLM).to receive(:chat).and_return(chat_double)
      allow(chat_double).to receive(:with_instructions).and_return(chat_double)
      allow(chat_double).to receive(:with_schema).and_return(chat_double)
      allow(chat_double).to receive(:ask).and_return(response)

      expect(described_class.decompose("anything", %i[walk_in_session])).to eq([])
    end
  end
end
