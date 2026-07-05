# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Chat do
  describe "STATUSES (shared with ReAct — design §3.2)" do
    it "keeps the original four assistant values stable" do
      expect(described_class::STATUSES).to include(open: 0, active: 1, closed: 2, error: 3)
    end

    it "adds the ReAct §5.2 states on fixed integers" do
      expect(described_class::STATUSES).to include(
        pending: 4,
        running: 5,
        blocked: 6,
        awaiting_confirmation: 7,
        awaiting_input: 8,
        paused: 9,
        completed: 10,
        failed: 11,
        halted: 12
      )
    end

    it "is frozen" do
      expect(described_class::STATUSES).to be_frozen
    end

    it "keeps the prefixed assistant API working" do
      chat = described_class.create!
      expect(chat.status_open?).to be(true)
      chat.status_closed!
      expect(chat.reload.status_closed?).to be(true)
    end
  end
end
