# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ConfirmGate do
  describe ".affirmative?" do
    it "matches bare 'yes'" do
      expect(described_class.affirmative?("yes")).to be true
    end
    it "matches 'OK'" do
      expect(described_class.affirmative?("OK")).to be true
    end
    it "matches 'sige'" do
      expect(described_class.affirmative?("sige")).to be true
    end
    it "matches 'oo'" do
      expect(described_class.affirmative?("oo")).to be true
    end
    it "matches 'yes.'" do
      expect(described_class.affirmative?("yes.")).to be true
    end
    it "does not match 'yes and queue Bob'" do
      expect(described_class.affirmative?("yes and queue Bob")).to be false
    end
    it "does not match empty" do
      expect(described_class.affirmative?("")).to be false
    end
    it "does not match 'no'" do
      expect(described_class.affirmative?("no")).to be false
    end
  end

  describe ".negative?" do
    it "matches bare 'no'" do
      expect(described_class.negative?("no")).to be true
    end
    it "matches 'cancel'" do
      expect(described_class.negative?("cancel")).to be true
    end
    it "matches 'hindi'" do
      expect(described_class.negative?("hindi")).to be true
    end
    it "does not match 'no, create Jane instead'" do
      expect(described_class.negative?("no, create Jane instead")).to be false
    end
    it "does not match 'yes'" do
      expect(described_class.negative?("yes")).to be false
    end
  end

  describe ".confirmation_request?" do
    it "matches 'Confirm? (yes/no)'" do
      expect(described_class.confirmation_request?("Confirm? (yes/no)")).to be true
    end
    it "matches 'shall I proceed?'" do
      expect(described_class.confirmation_request?("Shall I proceed?")).to be true
    end
    it "matches 'should I create...'" do
      expect(described_class.confirmation_request?("Should I create the customer?")).to be true
    end
    it "does not match 'Found John Smith.'" do
      expect(described_class.confirmation_request?("Found John Smith.")).to be false
    end
  end

  describe ".evaluate" do
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"pending_action" => {"summary" => "Create John", "category" => "customer_ops"}}
      )
    end
    let(:chat_idle) { build_stubbed(:assistant_chat, ai_session: {}) }

    it "returns :open when pending exists AND user message is affirmative" do
      expect(described_class.evaluate(chat_with_pending, "yes")).to eq(:open)
    end

    it "returns :closed when pending exists but message has trailing content" do
      expect(described_class.evaluate(chat_with_pending, "yes and queue Bob")).to eq(:closed)
    end

    it "returns :closed when no pending action" do
      expect(described_class.evaluate(chat_idle, "yes")).to eq(:closed)
    end

    it "returns :closed when message is negative" do
      expect(described_class.evaluate(chat_with_pending, "no")).to eq(:closed)
    end
  end

  describe ".option_pick?" do
    it("matches '1'") { expect(described_class.option_pick?("1")).to be true }
    it("matches '(2)'") { expect(described_class.option_pick?("(2)")).to be true }
    it("matches '3.'") { expect(described_class.option_pick?("3.")).to be true }
    it("does NOT match '1 queue alice'") { expect(described_class.option_pick?("1 queue alice")).to be false }
    it("does NOT match '0'") { expect(described_class.option_pick?("0")).to be false }
    it("does NOT match '12'") { expect(described_class.option_pick?("12")).to be false }
  end

  describe ".option_pick" do
    it("returns the integer") { expect(described_class.option_pick("(2)")).to eq(2) }
    it("returns nil on miss") { expect(described_class.option_pick("yes")).to be_nil }
  end

  describe ".confirmation_request? with enumerated options" do
    it "matches '(1) Queue Alice (2) Queue any (3) Cancel'" do
      expect(described_class.confirmation_request?("(1) Queue Alice (2) Queue any (3) Cancel")).to be true
    end
  end

  describe ".evaluate with option pick" do
    let(:chat_with_pending) do
      build_stubbed(
        :assistant_chat,
        ai_session: {"pending_action" => {"summary" => "options...", "category" => "session_ops"}}
      )
    end
    let(:chat_idle) { build_stubbed(:assistant_chat, ai_session: {}) }

    it "opens gate when message is a digit and pending exists" do
      expect(described_class.evaluate(chat_with_pending, "1")).to eq(:open)
    end

    it "stays closed when digit but no pending" do
      expect(described_class.evaluate(chat_idle, "1")).to eq(:closed)
    end
  end
end
