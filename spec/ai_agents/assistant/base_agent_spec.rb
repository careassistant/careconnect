# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BaseAgent do
  describe ".affirmative?" do
    it { expect(described_class.affirmative?("yes")).to be true }
    it { expect(described_class.affirmative?("Yes please")).to be true }
    it { expect(described_class.affirmative?("ok")).to be true }
    it { expect(described_class.affirmative?("yep")).to be true }
    it { expect(described_class.affirmative?("Confirm")).to be true }
    it { expect(described_class.affirmative?("go ahead")).to be true }
    it { expect(described_class.affirmative?("nope")).to be false }
    it { expect(described_class.affirmative?("uhh")).to be false }
    it { expect(described_class.affirmative?("")).to be false }
    it { expect(described_class.affirmative?(nil)).to be false }
  end

  describe ".negative?" do
    it { expect(described_class.negative?("no")).to be true }
    it { expect(described_class.negative?("Cancel")).to be true }
    it { expect(described_class.negative?("change")).to be true }
    it { expect(described_class.negative?("yes")).to be false }
  end

  describe "#serialize" do
    it "returns state and collected by default" do
      agent = described_class.new(state: :resolving, collected: { foo: 1 })
      expect(agent.serialize).to eq(state: :resolving, collected: { foo: 1 })
    end

    it "merges extra_serialize from subclass" do
      klass = Class.new(described_class) do
        def initialize(*); super; @extra = "hi"; end
        private def extra_serialize = { extra: @extra }
      end
      expect(klass.new.serialize).to include(extra: "hi")
    end
  end

  describe "#advance" do
    it "raises NotImplementedError on the base class" do
      expect { described_class.new.advance("yes") }.to raise_error(NotImplementedError)
    end
  end
end
