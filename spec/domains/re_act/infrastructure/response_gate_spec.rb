# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Infrastructure::ResponseGate do
  def ranked(*text_score_pairs)
    text_score_pairs
      .each_with_index
      .map { |(text, score), i| {doc_id: i, score: score, text: text} }
      .sort_by { |r| -r[:score] }
  end

  let(:sentinel) { described_class::SENTINEL }

  it "is a response when an option ranks above the sentinel by the margin" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_return(ranked(["1. Approve", 0.62], [sentinel, 0.01]))
    expect(described_class.response_to_options?("yes", %w[Approve Deny])).to be(true)
  end

  it "is a shift when the sentinel wins" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_return(ranked(["1. Approve", 0.01], [sentinel, 0.40]))
    expect(described_class.response_to_options?("queue customer mark", %w[Approve Deny])).to be(false)
  end

  it "is a shift when the lead over the sentinel is below the margin" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_return(ranked(["1. Approve", 0.20], [sentinel, 0.19]))
    expect(described_class.response_to_options?("borderline", %w[Approve Deny])).to be(false)
  end

  it "numbers the option labels before ranking" do
    expect(ReAct::Infrastructure::Reranker).to receive(:rank)
      .with("yes", ["1. Approve", "2. Deny", sentinel])
      .and_return(ranked(["1. Approve", 0.62], [sentinel, 0.01]))
    described_class.response_to_options?("yes", %w[Approve Deny])
  end

  it "safe-defaults to a response when the reranker fails" do
    allow(ReAct::Infrastructure::Reranker).to receive(:rank).and_raise(ReAct::Infrastructure::Reranker::Error, "boom")
    expect(described_class.response_to_options?("anything", %w[Approve Deny])).to be(true)
  end

  it "is not a response when the reply is blank or there are no options" do
    expect(described_class.response_to_options?("  ", %w[Approve Deny])).to be(false)
    expect(described_class.response_to_options?("yes", [])).to be(false)
  end
end
