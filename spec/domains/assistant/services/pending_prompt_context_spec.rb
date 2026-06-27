# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::PendingPromptContext do
  def user_messages(*resolve_texts)
    msgs = resolve_texts.map { |t| double(resolve_text: t) }
    chat = double("chat")
    allow(chat).to receive_message_chain(:messages, :by, :order, :last).and_return(msgs)
    chat
  end

  describe ".build" do
    let(:previous_message) { double(options: [{"label" => "Alice"}, {"label" => "Bob"}]) }
    let(:chat) { user_messages("queue Bob for a haircut", "Alice") } # [prior, current]

    before do
      allow(Catalog::Service).to receive_message_chain(:available, :pluck).and_return(["Haircut"])
      allow(Catalog::Product).to receive_message_chain(:available, :pluck).and_return(["Shampoo"])
      allow(Assistant::DialogueEntities).to receive(:for).with(chat).and_return("her" => "Maria")
    end

    subject(:ctx) { described_class.build(chat: chat, previous_message: previous_message, category: :session_ops) }

    it "extracts the option labels" do
      expect(ctx.options).to eq(%w[Alice Bob])
    end

    it "maps the category to a frame anchor" do
      expect(ctx.frame_anchor).to eq(described_class::FRAME_ANCHORS[:session_ops])
    end

    it "uses the user message before the current one as the prior message" do
      expect(ctx.prior_user_message).to eq("queue Bob for a haircut")
    end

    it "combines service and product names into the catalog" do
      expect(ctx.catalog).to eq(%w[Haircut Shampoo])
    end

    it "delegates the entity map to DialogueEntities" do
      expect(ctx.entities).to eq("her" => "Maria")
    end
  end

  describe "frame anchor fallback" do
    let(:chat) { user_messages("hi") }

    before do
      allow(Catalog::Service).to receive_message_chain(:available, :pluck).and_return([])
      allow(Catalog::Product).to receive_message_chain(:available, :pluck).and_return([])
      allow(Assistant::DialogueEntities).to receive(:for).and_return({})
    end

    it "falls back to the default frame for an unknown category" do
      ctx = described_class.build(chat: chat, previous_message: double(options: []), category: :something_else)
      expect(ctx.frame_anchor).to eq(described_class::DEFAULT_FRAME)
    end
  end

  describe ".build options edge cases" do
    let(:chat) { user_messages("only one") }

    before do
      allow(Catalog::Service).to receive_message_chain(:available, :pluck).and_return([])
      allow(Catalog::Product).to receive_message_chain(:available, :pluck).and_return([])
      allow(Assistant::DialogueEntities).to receive(:for).and_return({})
    end

    it "returns no options when the prompt carried none" do
      ctx = described_class.build(chat: chat, previous_message: double(options: []), category: :session_ops)
      expect(ctx.options).to eq([])
    end

    it "returns a blank prior message when there is no earlier user turn" do
      ctx = described_class.build(chat: chat, previous_message: double(options: []), category: :session_ops)
      expect(ctx.prior_user_message).to eq("")
    end
  end
end
