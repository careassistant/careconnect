# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::SessionOrchestrator do
  describe "constant resolution" do
    it "is defined under Assistant::, not Assistant::AI::" do
      expect(defined?(Assistant::SessionOrchestrator)).to eq("constant")
      expect { Assistant::AI::SessionOrchestrator }.to raise_error(NameError)
    end
  end
end
