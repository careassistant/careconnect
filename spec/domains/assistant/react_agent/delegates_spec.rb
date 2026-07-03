# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReactAgent delegate plugin surface" do
  describe "DELEGATES registry" do
    it "maps ask_desk to the Desk delegate" do
      expect(Assistant::ReactAgent::DELEGATES).to eq(ask_desk: Assistant::ReactAgent::Delegates::Desk)
    end

    it "is frozen" do
      expect(Assistant::ReactAgent::DELEGATES).to be_frozen
    end
  end

  describe "Prompt.delegate_descriptions" do
    it "renders one '### <name>' section per registry entry from its DESCRIPTION" do
      section = Assistant::ReactAgent::Prompt.delegate_descriptions

      expect(section).to start_with("### ask_desk\n")
      expect(section).to include("Delegate to the read-only desk assistant")
      expect(section).to include("Arguments: query: string — the question, in natural language.")
    end

    it "keeps the built prompt carrying the generated section" do
      expect(Assistant::ReactAgent::Prompt.build)
        .to include(Assistant::ReactAgent::Prompt.delegate_descriptions)
    end
  end

  describe "Delegates::Base contract" do
    it "exposes DESCRIPTION via .description" do
      klass = Class.new(Assistant::ReactAgent::Delegates::Base)
      klass.const_set(:DESCRIPTION, "Does things. Arguments: query: string.")

      expect(klass.description).to eq("Does things. Arguments: query: string.")
    end

    it "raises NotImplementedError from Base#call" do
      base = Assistant::ReactAgent::Delegates::Base.new(chat: build(:assistant_chat))

      expect { base.call({}) }.to raise_error(NotImplementedError)
    end
  end

  describe "subclass configuration" do
    it "derives actions from the subclass's own toolbox and delegates" do
      subclass = Class.new(Assistant::ReactAgent)
      subclass.define_singleton_method(:toolbox) { {fake_tool: Assistant::Tools::ListQueue} }
      subclass.define_singleton_method(:delegates) { {} }

      expect(subclass.actions).to eq(%w[fake_tool final_answer])
    end

    it "keeps the root agent's action list unchanged" do
      expect(Assistant::ReactAgent.actions)
        .to eq(Assistant::ReactAgent::TOOLBOX.keys.map(&:to_s) + %w[ask_desk final_answer])
    end
  end
end
