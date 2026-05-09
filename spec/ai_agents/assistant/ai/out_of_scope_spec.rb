# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::OutOfScope do
  describe ".respond" do
    it "returns the default refusal" do
      reply = described_class.respond("delete customer C-JDC")
      expect(reply).to be_a(String)
      expect(reply).not_to be_empty
    end
  end
end
