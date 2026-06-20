# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PlatformKnowledge do
  subject(:content) { described_class::CONTENT }

  it "states the revenue concern in a currency-neutral way" do
    expect(content).to include("revenue is zero")
    expect(content).not_to include("revenue is $0")
  end

  it "describes capabilities without first-person action promises" do
    expect(content).not_to match(/\bI'll\b/)
    expect(content).not_to match(/\bI can't do those\b/)
  end

  it "still documents the core concepts and concern thresholds" do
    expect(content).to include("walk-in")
    expect(content).to include("regular")
    expect(content).to include("20 minutes")
    expect(content).to include("5 or more")
    expect(content).to include("past noon")
  end
end
