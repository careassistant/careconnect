# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent, type: :model do
  describe "instructions" do
    it "includes queue-and-start walk-in procedure" do
      expect(described_class.instructions).to include("Queue [code] and immediately start")
    end
  end
end
