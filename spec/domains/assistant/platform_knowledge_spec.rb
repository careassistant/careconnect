require "rails_helper"

RSpec.describe Assistant::PlatformKnowledge do
  describe "CONTENT" do
    subject(:content) { described_class::CONTENT }

    it "is a frozen, non-empty string" do
      expect(content).to be_a(String)
      expect(content).to be_frozen
      expect(content).not_to be_empty
    end

    it "covers the four knowledge areas" do
      expect(content).to match(/patronage/i)        # concepts
      expect(content).to match(/walk-?in/i)
      expect(content).to match(/regular/i)
      expect(content).to match(/start.*session/i)   # how-to
      expect(content).to match(/concern/i)          # business rules
      expect(content).to match(/cashier/i)
    end
  end
end
