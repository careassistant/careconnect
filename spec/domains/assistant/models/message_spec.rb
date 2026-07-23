# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Message, type: :model do
  let!(:account) { create(:account) }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(ai_model: ai_model, account: account) }

  after do
    Assistant::TransientSystemMessage.reset
  end

  describe "#to_llm" do
    context "with a plain system message" do
      let(:message) do
        chat.messages.create!(role: :system, content: "You are an assistant")
      end

      it "returns the raw content string via super" do
        expect(message.to_llm.content).to eq("You are an assistant")
      end
    end

    context "with a user message" do
      let(:message) do
        chat.messages.create!(role: :user, content: "Queue Maria")
      end

      it "returns the raw content string" do
        expect(message.to_llm.content).to eq("Queue Maria")
      end
    end

    context "when content_raw is a Hash" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: nil)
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
        chat.messages.create!(role: :system, content: transient_content)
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
          chat.messages.create!(role: :system, content: multi_transient_content)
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
          chat.messages.create!(role: :system, content: "plain system text")
        end

        it "falls through to super and returns the plain content" do
          expect(message.to_llm.content).to eq("plain system text")
        end
      end

      context "when transient_system_messages key is absent from the JSON" do
        let(:message) do
          chat.messages.create!(role: :system, content: '{"other_key":"value"}')
        end

        it "falls through to super and returns the raw content" do
          expect(message.to_llm.content).to eq('{"other_key":"value"}')
        end
      end
    end
  end

  describe "#message_record" do
    # A ReAct root reply always carries real prose in `content` (it has no
    # output_schema) with any derived chart data stashed additively into
    # content_raw by ReAct::ChatJob#persist_reply_extras! — a different AR class
    # (ReAct::Message) writing the exact same assistant_messages row this
    # model reads. `content.presence || content_raw` would otherwise let the
    # prose branch hide that chart data from the reply this model builds.
    context "when content_raw carries charts alongside prose content" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: "Here's the revenue chart.")
        msg.content_raw = {"charts" => [{"type" => "bar", "title" => "Revenue"}]}
        msg.save!
        msg
      end

      it "merges the persisted charts into the reply content" do
        expect(message.message_record.dig("reply", "content"))
          .to eq("charts" => [{"type" => "bar", "title" => "Revenue"}])
      end

      # resolve_text's own priority is separate from the content-field merge above:
      # the chart title outranks prose in the TEXT field whenever content isn't
      # itself a JSON blob carrying its own "charts" key (i.e. this is plain prose,
      # not the old fully-structured shape) — see the "fully structured" context
      # below for the other side of that split.
      it "resolves the chart's title as the reply text, ahead of the plain prose" do
        expect(message.message_record.dig("reply", "text")).to eq("Revenue")
      end
    end

    # Same additive-merge path as charts, for the parked-task list + reminder
    # ReAct::ChatJob#persist_reply_extras! stashes onto a completion reply, so
    # the pinned "N tasks waiting" card survives a page reload.
    context "when content_raw carries the task list and reminder alongside prose content" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: "Mark is queued.")
        msg.content_raw = {
          "tasks" => [{"id" => 1, "label" => "Start Neil with Alice?", "status" => "parked"}],
          "reminder" => "You still have a task waiting: Start Neil with Alice?."
        }
        msg.save!
        msg
      end

      it "merges the persisted task list and reminder into the reply content" do
        expect(message.message_record.dig("reply", "content")).to eq(
          "tasks" => [{"id" => 1, "label" => "Start Neil with Alice?", "status" => "parked"}],
          "reminder" => "You still have a task waiting: Start Neil with Alice?."
        )
      end

      it "keeps the prose as the reply text" do
        expect(message.message_record.dig("reply", "text")).to eq("Mark is queued.")
      end
    end

    context "when content_raw is blank" do
      let(:message) { chat.messages.create!(role: :assistant, content: "Just text, no chart.") }

      it "returns the plain prose string as content, unchanged" do
        expect(message.message_record.dig("reply", "content")).to eq("Just text, no chart.")
      end
    end

    context "when content_raw carries charts with no prose content at all" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: nil)
        msg.content_raw = {"charts" => [{"type" => "bar", "title" => "Revenue"}]}
        msg.save!
        msg
      end

      it "falls back to the chart's title as the reply text" do
        expect(message.message_record.dig("reply", "text")).to eq("Revenue")
      end
    end

    context "when content_raw carries several charts with no prose content" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: nil)
        msg.content_raw = {
          "charts" => [{"type" => "bar", "title" => "Revenue"}, {"type" => "line", "title" => "Sessions"}]
        }
        msg.save!
        msg
      end

      it "joins every chart's title into the fallback text" do
        expect(message.message_record.dig("reply", "text")).to eq("Revenue Sessions")
      end
    end

    context "when content_raw has charts but none carry a title" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: nil)
        msg.content_raw = {"charts" => [{"type" => "bar"}]}
        msg.save!
        msg
      end

      it "falls through to the raw content_raw hash instead of an empty string" do
        expect(message.message_record.dig("reply", "text")).to eq(message.content_raw.to_s)
      end
    end

    context "when content_raw is a Hash with no charts key at all" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: nil)
        msg.content_raw = {"status" => "done"}
        msg.save!
        msg
      end

      it "does not raise, and falls through to the raw content_raw hash" do
        expect { message.message_record }.not_to raise_error
        expect(message.message_record.dig("reply", "text")).to eq(message.content_raw.to_s)
      end
    end

    context "when the reply is fully structured with blank prose content (existing/old-system shape)" do
      let(:message) do
        msg             = chat.messages.build(role: :assistant, content: nil)
        msg.content_raw = {"message" => "Revenue by status.", "charts" => [{"type" => "bar"}]}
        msg.save!
        msg
      end

      it "keeps existing behavior: content is the whole content_raw hash" do
        expect(message.message_record.dig("reply", "content"))
          .to eq("message" => "Revenue by status.", "charts" => [{"type" => "bar"}])
      end
    end
  end
end
