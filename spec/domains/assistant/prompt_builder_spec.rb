# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PromptBuilder do
  describe "BASE_PROMPT" do
    it "describes the salon/barbershop staff assistant role" do
      expect(described_class::BASE_PROMPT).to match(/salon|barbershop|spa/i)
      expect(described_class::BASE_PROMPT).to match(/staff assistant/i)
    end

    it "instructs to confirm writes" do
      expect(described_class::BASE_PROMPT).to match(/confirm/i)
    end

    it "instructs reads can run without confirmation" do
      expect(described_class::BASE_PROMPT).to match(/read/i)
    end

    it "does NOT embed today's date" do
      expect(described_class::BASE_PROMPT).not_to match(/2026|today's date/i)
    end

    it "does NOT embed organization name" do
      expect(described_class::BASE_PROMPT).not_to match(/organization|acme/i)
    end

    it "is frozen" do
      expect(described_class::BASE_PROMPT).to be_frozen
    end
  end

  describe "BASE_PROMPT session lifecycle guidance" do
    it "describes the two-step queue+start chain" do
      expect(described_class::BASE_PROMPT).to match(/queue_customer/i)
      expect(described_class::BASE_PROMPT).to match(/start_queued_session/i)
    end

    it "does NOT reference the removed start_walk_in_session tool" do
      expect(described_class::BASE_PROMPT).not_to match(/start_walk_in_session/i)
    end

    it "instructs to use find_active_session before finish" do
      expect(described_class::BASE_PROMPT).to match(/find_active_session/i)
    end

    it "still describes the busy-provider numbered options" do
      expect(described_class::BASE_PROMPT).to match(/\(1\) Queue/)
      expect(described_class::BASE_PROMPT).to match(/\(3\) Cancel/)
    end

    it "still describes currently_busy check" do
      expect(described_class::BASE_PROMPT).to match(/currently_busy/)
    end
  end

  describe "BASE_PROMPT reports section" do
    it "instructs to call count_walk_ins_today for reports" do
      expect(described_class::BASE_PROMPT).to match(/count_walk_ins_today/i)
    end

    it "instructs to call count_new_customers_today for reports" do
      expect(described_class::BASE_PROMPT).to match(/count_new_customers_today/i)
    end

    it "instructs to call orders_summary_today for reports" do
      expect(described_class::BASE_PROMPT).to match(/orders_summary_today/i)
    end

    it "describes reports as read-only (no confirm)" do
      expect(described_class::BASE_PROMPT).to match(/read[\s-]?only/i)
    end
  end

  describe "CONFIRMED_NUDGE" do
    it "has a %<summary>s format placeholder" do
      expect(described_class::CONFIRMED_NUDGE).to include("%<summary>s")
    end

    it "is frozen" do
      expect(described_class::CONFIRMED_NUDGE).to be_frozen
    end
  end

  describe "OUT_OF_SCOPE_REPLY" do
    it "explains the assistant's scope and refers users to the admin panel" do
      expect(described_class::OUT_OF_SCOPE_REPLY).to match(/admin panel/i)
    end

    it "is frozen" do
      expect(described_class::OUT_OF_SCOPE_REPLY).to be_frozen
    end
  end
end
