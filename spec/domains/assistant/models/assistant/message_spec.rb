# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Message, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }

  after do
    Assistant::TransientSystemMessage.reset
  end

  describe "#to_llm" do
    context "with a plain system message" do
      let(:message) do
        chat.assistant_messages.create!(role: :system, content: "You are an assistant")
      end

      it "returns the raw content string via super" do
        expect(message.to_llm.content).to eq("You are an assistant")
      end
    end

    context "with a user message" do
      let(:message) do
        chat.assistant_messages.create!(role: :user, content: "Queue Maria")
      end

      it "returns the raw content string" do
        expect(message.to_llm.content).to eq("Queue Maria")
      end
    end

    context "when content_raw is a Hash" do
      let(:message) do
        msg             = chat.assistant_messages.build(role: :assistant, content: nil)
        msg.content_raw = {"status" => "done", "message" => "Session started"}
        msg.save!
        msg
      end

      it "returns a JSON string" do
        expect(message.to_llm.content).to be_a(String)
      end

      it "includes the hash values serialized as JSON" do
        content = message.to_llm.content
        expect(content).to include("done")
        expect(content).to include("Session started")
      end

      it "does not return a RubyLLM::Content::Raw object" do
        expect(message.to_llm.content).not_to be_a(RubyLLM::Content::Raw)
      end
    end

    context "with transient system messages" do
      let(:transient_content) do
        {transient_system_messages: ["available_providers_today"]}.to_json
      end

      let(:message) do
        chat.assistant_messages.create!(role: :system, content: transient_content)
      end

      context "when provider data is set" do
        before do
          Assistant::TransientSystemMessage.available_providers_today = [
            {"name" => "Dr. Smith", "code" => "P001"}
          ]
        end

        it "returns a String" do
          expect(message.to_llm.content).to be_a(String)
        end

        it "includes the provider code in the TOON output" do
          expect(message.to_llm.content).to include("P001")
        end

        it "includes the transient key name in the TOON output" do
          expect(message.to_llm.content).to include("available_providers_today")
        end
      end

      context "when no transient data is set" do
        it "returns a String without raising" do
          expect { message.to_llm.content }.not_to raise_error
          expect(message.to_llm.content).to be_a(String)
        end
      end

      context "when multiple transient keys are listed" do
        let(:multi_transient_content) do
          {transient_system_messages: %w[available_providers_today customer_waiting_list]}.to_json
        end

        let(:message) do
          chat.assistant_messages.create!(role: :system, content: multi_transient_content)
        end

        before do
          Assistant::TransientSystemMessage.available_providers_today = [{"code" => "P001"}]
          Assistant::TransientSystemMessage.customer_waiting_list     = [{"code" => "C001"}]
        end

        it "includes all provider codes in the output" do
          content = message.to_llm.content
          expect(content).to include("P001")
          expect(content).to include("C001")
        end
      end

      context "when the content is not valid JSON" do
        let(:message) do
          chat.assistant_messages.create!(role: :system, content: "plain system text")
        end

        it "falls through to super and returns the plain content" do
          expect(message.to_llm.content).to eq("plain system text")
        end
      end

      context "when transient_system_messages key is absent from the JSON" do
        let(:message) do
          chat.assistant_messages.create!(role: :system, content: '{"other_key":"value"}')
        end

        it "falls through to super and returns the raw content" do
          expect(message.to_llm.content).to eq('{"other_key":"value"}')
        end
      end
    end
  end
end
