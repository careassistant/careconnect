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

    it "instructs to check provider availability for walk-ins" do
      expect(described_class::BASE_PROMPT).to match(/currently_busy/i)
    end

    it "instructs to present numbered options when provider is busy" do
      expect(described_class::BASE_PROMPT).to match(/\(1\) Queue/i)
      expect(described_class::BASE_PROMPT).to match(/\(2\) Queue/i)
      expect(described_class::BASE_PROMPT).to match(/\(3\) Cancel/i)
    end

    it "instructs to use list_available_providers when no provider was named" do
      expect(described_class::BASE_PROMPT).to match(/list_available_providers/i)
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
