# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::BaseTool, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  describe "#handle_terminal_halt" do
    let(:fake_response_class) do
      Class.new do
        attr_reader :content

        def initialize(content)
          @content = content
        end

        def is_a?(klass)
          klass == RubyLLM::Tool::Halt
        end
      end
    end

    it "halts when status is 'done'" do
      response = fake_response_class.new({status: "done", message: "ok"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).to be_a(RubyLLM::Tool::Halt)
    end

    it "halts when status is 'unfulfilled'" do
      response = fake_response_class.new({status: "unfulfilled", message: "fail"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).to be_a(RubyLLM::Tool::Halt)
    end

    it "halts when status is 'idle'" do
      response = fake_response_class.new({status: "idle", message: "out of scope"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).to be_a(RubyLLM::Tool::Halt)
    end

    it "does not halt when status is 'need feedback' (returns content string)" do
      response = fake_response_class.new({status: "need feedback", message: "more info?"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).not_to be_a(RubyLLM::Tool::Halt)
      expect(result).to be_a(String)
    end

    it "does not halt when status is 'waiting confirmation' (returns content string)" do
      response = fake_response_class.new({status: "waiting confirmation", message: "yes/no?"}.to_json)
      result = tool.handle_terminal_halt(response)
      expect(result).not_to be_a(RubyLLM::Tool::Halt)
      expect(result).to be_a(String)
    end
  end
end
