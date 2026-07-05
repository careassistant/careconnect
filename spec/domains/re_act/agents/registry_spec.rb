# frozen_string_literal: true

require "rails_helper"

RSpec.describe ReAct::Agents::Registry do
  let(:definition) do
    Class.new do
      def self.name   = "TempAgents::Alpha"
      def self.config = Struct.new(:description).new("does alpha things")
    end
  end

  after { described_class.unregister("alpha") }

  it "registers and resolves a definition by name" do
    described_class.register("alpha", definition)
    expect(described_class.resolve(:alpha)).to eq(definition)
    expect(described_class.names).to include("alpha")
  end

  it "answers description_for from the definition's config" do
    described_class.register("alpha", definition)
    expect(described_class.description_for(:alpha)).to eq("does alpha things")
  end

  it "raises KeyError for an unknown name" do
    expect { described_class.resolve("nope") }.to raise_error(KeyError, /no agent registered/)
  end

  it "raises DuplicateName when a different class takes a registered name" do
    other = Class.new { def self.name = "TempAgents::Beta" }
    described_class.register("alpha", definition)
    expect { described_class.register("alpha", other) }
      .to raise_error(described_class::DuplicateName)
  end

  it "allows the same class name to re-register (code reload)" do
    described_class.register("alpha", definition)
    reloaded = Class.new { def self.name = "TempAgents::Alpha" }
    expect { described_class.register("alpha", reloaded) }.not_to raise_error
    expect(described_class.resolve("alpha")).to eq(reloaded)
  end
end
