# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::CategoryClassifier do
  describe "CATEGORIES" do
    it "contains the eight category symbols" do
      expect(described_class::CATEGORIES).to contain_exactly(
        :customer_ops, :session_ops, :analytics, :lookup, :attendance_ops, :multi, :meta, :out_of_scope
      )
    end
  end

  # The centroid path is the hot path: most messages are classified locally
  # without an LLM call. These tests verify that when CentroidClassifier
  # returns a confident result, CategoryClassifier short-circuits immediately.
  describe ".classify — centroid-first routing (primary path)" do
    context "when CentroidClassifier is confident" do
      {
        "find Bob" => :lookup,
        "walk-in John with Alice" => :session_ops,
        "queue Carl" => :session_ops,
        "how's today going" => :analytics,
        "what can you do?" => :meta,
        "delete everything" => :out_of_scope
      }.each do |message, category|
        it "returns :#{category} for #{message.inspect} without calling Mistral" do
          allow(Assistant::CentroidClassifier).to receive(:classify).with(message).and_return(category)
          expect(RubyLLM).not_to receive(:chat)
          expect(described_class.classify(message)).to eq(category)
        end
      end
    end

    context "when CentroidClassifier returns :multi (a low-confidence tie)" do
      # A centroid tie is "uncertain", not a decision — and routing it straight
      # to the write lane is the bug we fixed. It must defer to the LLM, which
      # reasons about intent and still confirms a genuine multi as :multi.
      it "defers to the LLM rather than treating the tie as a final category" do
        allow(Assistant::CentroidClassifier).to receive(:classify).with("add John and queue him").and_return(:multi)
        allow(RubyLLM).to receive(:chat).and_return(
          double(with_instructions: double(with_schema: double(ask: double(content: {"category" => "multi"}))))
        )

        expect(described_class.classify("add John and queue him")).to eq(:multi)
        expect(RubyLLM).to have_received(:chat)
      end

      it "lets the LLM resolve an ambiguous read-lane tie to a single category" do
        allow(Assistant::CentroidClassifier).to receive(:classify).and_return(:multi)
        allow(RubyLLM).to receive(:chat).and_return(
          double(with_instructions: double(with_schema: double(ask: double(content: {"category" => "analytics"}))))
        )

        expect(described_class.classify("report customers last week, compare walkin vs regular")).to eq(:analytics)
      end
    end

    context "analytics queries routed by centroid (real embedder)", :embedder do
      before { allow(Assistant::CategoryCentroids).to receive(:for).and_call_original }

      it "classifies 'top services by revenue this week' as :analytics without calling Mistral" do
        expect(RubyLLM).not_to receive(:chat)
        expect(described_class.classify("top services by revenue this week")).to eq(:analytics)
      end
    end

    context "when CentroidClassifier returns nil" do
      it "falls back to the LLM classifier" do
        allow(Assistant::CentroidClassifier).to receive(:classify).and_return(nil)
        allow(RubyLLM).to receive(:chat).and_return(
          double(with_instructions: double(with_schema: double(ask: double(content: {"category" => "out_of_scope"}))))
        )
        expect(described_class.classify("delete everything")).to eq(:out_of_scope)
      end
    end
  end
end

# LLM fallback path — CentroidClassifier is forced to nil so every case
# exercises llm_classify (Mistral structured output). In production the centroid
# handles most of these; these tests exist as a safety net for messages that
# fall below the confidence threshold.
RSpec.describe Assistant::CategoryClassifier, :mistral do
  before { allow(Assistant::CentroidClassifier).to receive(:classify).and_return(nil) }

  describe ".classify (LLM fallback)" do
    cases = {
      "add John Smith" => :customer_ops,
      "update Alice's phone" => :customer_ops,
      "walk-in John with Alice" => :session_ops,
      "queue Carl" => :session_ops,
      "finish session S-ABC" => :session_ops,
      "find Bob" => :lookup,
      "who's waiting?" => :lookup,
      "is Alice free?" => :lookup,
      "what's Bob's phone?" => :lookup,
      "report" => :analytics,
      "status update" => :analytics,
      "how's today going" => :analytics,
      "give me today's stats" => :analytics,
      "summary" => :analytics,
      "add John and queue him" => :multi,
      "what can you do?" => :meta,
      "help" => :meta,
      "delete customer" => :out_of_scope,
      "export today's sales" => :out_of_scope
    }

    cases.each do |message, expected|
      it "classifies #{message.inspect} as :#{expected}",
        vcr: {
          cassette_name: "assistant/category_classifier/#{expected}_#{message.parameterize}",
          match_requests_on: %i[method uri]
        } do
        expect(described_class.classify(message)).to eq(expected)
      end
    end

    it "defaults to :out_of_scope when ruby_llm raises" do
      allow(RubyLLM).to receive(:chat).and_raise(StandardError, "boom")
      expect(described_class.classify("anything")).to eq(:out_of_scope)
    end

    it "classifies \"revenue this week\" as :analytics" do
      skip "needs cassette with live Mistral key"
    end

    it "classifies \"top services by revenue\" as :analytics" do
      skip "needs cassette with live Mistral key"
    end

    {
      "what are the types of customer?" => :meta,
      "how do I start a session?" => :meta,
      "when is a concern raised?" => :meta,
      "start a session for John with Alice" => :session_ops
    }.each do |message, expected|
      it "classifies #{message.inspect} as :#{expected}",
        vcr: {
          cassette_name: "assistant/category_classifier/#{expected}_#{message.parameterize}",
          match_requests_on: %i[method uri]
        } do
        expect(described_class.classify(message)).to eq(expected)
      end
    end
  end
end
