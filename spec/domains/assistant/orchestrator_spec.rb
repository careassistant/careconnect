# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::Orchestrator do
  let(:chat) { create(:assistant_chat) }

  describe ".call — unfulfilled dispatch" do
    it "clears the dispatch ai_session and emits a :done reply without closing the dispatch" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:customer_ops)
      allow_any_instance_of(described_class).to receive(:interrupt_on_updated_instructions!)

      chat.update!(ai_session: {"category" => "customer_ops", "awaiting" => "confirmation"})
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :customer_ops)

      unfulfilled_resp = double(
        "response",
        content: {
          "status" => "unfulfilled",
          "confirmation_message" => "I couldn't figure that out — could you rephrase?"
        }
      )
      allow(dispatch).to receive(:ask).and_return(unfulfilled_resp)
      allow(Assistant::DispatchAgent).to receive(:find).and_return(dispatch)

      described_class.new(chat: chat).call(message: "do something unclear")

      expect(chat.reload.ai_session).to eq({})

      payload = JSON.parse(chat.reload.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("done")
      expect(payload["message"]).to eq("I couldn't figure that out — could you rephrase?")

      expect(dispatch.reload.status_open?).to be true
    end
  end

  describe ".call — read lane routing" do
    it "routes an :analytics message to the DeskAgent read lane" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(desk).to receive(:ask).and_return(double(content: "Revenue today: ₱0.00"))
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

      described_class.new(chat: chat).call(message: "revenue this week")

      expect(desk).to have_received(:ask).with("revenue this week")
    end

    it "sets awaiting=followup on the parent chat when the response ends with a question" do
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)
      desk_chat  = Assistant::DeskAgent.create_agent!(parent: chat)
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk_chat)
      fake_reply = instance_double(
        "RubyLLM::Message",
        content: {
          'status' => 'done',
          'message' => "Revenue this week was ₱7,800. Want me to break it down by day?"
        }
      )
      allow(desk_chat).to receive(:ask).and_return(fake_reply)

      described_class.new(chat: chat).call(message: "revenue this week")

      expect(chat.reload.ai_session).to include(
        "awaiting" => "followup",
        "category" => "analytics"
      )
    end

    it "routes a bare affirmative back to the DeskAgent when it has a pending follow-up question" do
      # Simulate a prior DeskAgent response that ended with a question
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      desk_chat = Assistant::DeskAgent.create_agent!(parent: chat)

      fake_reply = instance_double("RubyLLM::Message", content: "Here's the day-by-day breakdown.")
      allow(desk_chat).to receive(:ask).and_return(fake_reply)
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk_chat)

      described_class.new(chat: chat).call(message: "yes")

      # CategoryClassifier must NOT be called — routing is short-circuited
      expect(desk_chat).to have_received(:ask).with("yes")
    end
  end

  describe ".call — read lane desk chat lifecycle" do
    def stub_desk(message_text, status: "done")
      desk  = Assistant::DeskAgent.create_agent!(parent: chat)
      reply = instance_double("RubyLLM::Message", content: {"status" => status, "message" => message_text})
      allow(desk).to receive(:ask).and_return(reply)
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)
      desk
    end

    before { allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics) }

    it "closes the desk child chat when the read is unfulfilled" do
      desk = stub_desk("I can't break it down that way.", status: "unfulfilled")

      described_class.new(chat: chat).call(message: "chart something impossible")

      expect(desk.reload.status_closed?).to be true
    end

    it "clears any session state when the read is unfulfilled" do
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(false)
      stub_desk("I can't break it down that way.", status: "unfulfilled")

      described_class.new(chat: chat).call(message: "chart something impossible")

      expect(chat.reload.ai_session).to eq({})
    end

    it "leaves the desk child chat open after a fulfilled (done) read" do
      desk = stub_desk("Revenue this week was ₱7,800.")

      described_class.new(chat: chat).call(message: "revenue this week")

      expect(desk.reload.status_open?).to be true
    end

    it "leaves the desk child chat open when the read ends in a follow-up question" do
      desk = stub_desk("Revenue this week was ₱7,800. Break it down by day?")

      described_class.new(chat: chat).call(message: "revenue this week")

      expect(desk.reload.status_open?).to be true
    end

    it "leaves the desk child chat open during a read aside that preserves a pending write" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      # Keep routing deterministic: the message is not a continuation of the
      # pending write, so it classifies fresh into the read lane.
      allow(Assistant::ConfirmGate).to receive(:affirmative?).and_return(false)
      desk = stub_desk("Today's revenue is ₱500.")

      described_class.new(chat: chat).call(message: "today's revenue")

      expect(desk.reload.status_open?).to be true
    end
  end

  describe ".call — short-circuit: negative + pending" do
    it "broadcasts cancelled and clears pending when message is bare 'no'" do
      # Seed a pending write confirmation on the parent chat
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})

      expect { described_class.new(chat: chat).call(message: "no") }
        .to change { chat.reload.messages.where(role: "assistant").count }.by(1)

      expect(chat.messages.where(role: "assistant").last.content).to match(/cancelled/i)
      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
    end
  end

  describe ".call — short-circuit: reset" do
    it "emits an :abort reply naming the closed chat for a bare 'reset'" do
      expect { described_class.new(chat: chat).call(message: "reset") }
        .to change { chat.reload.messages.where(role: "assistant").count }.by(1)

      payload = JSON.parse(chat.messages.where(role: "assistant").last.content)
      expect(payload["status"]).to eq("abort")
      expect(payload["message"]).to match(/reset chat #{chat.id}.*closed/i)
    end

    it "marks the parent chat closed" do
      expect { described_class.new(chat: chat).call(message: "reset") }
        .to change { chat.reload.status_closed? }.from(false).to(true)
    end

    it "clears a pending action and closes an open dispatch child" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      dispatch = Assistant::DispatchAgent.create_agent!(parent: chat, category: :session_ops)

      described_class.new(chat: chat).call(message: "reset")

      expect(Assistant::SessionStore.pending?(chat.reload)).to be false
      expect(dispatch.reload.status_closed?).to be true
    end

    it "short-circuits before classifying the message" do
      expect(Assistant::CategoryClassifier).not_to receive(:classify)
      described_class.new(chat: chat).call(message: "reset")
    end
  end

  describe ".call — confirmation-first category resolution" do
    it "reuses the stored category on a bare affirmative without re-classifying" do
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      expect(Assistant::CategoryClassifier).not_to receive(:classify)

      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(desk).to receive(:ask).and_return(double(content: "Here's the breakdown."))
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

      described_class.new(chat: chat).call(message: "yes")

      expect(desk).to have_received(:ask).with("yes")
    end

    it "classifies a new goal when the message is not a confirmation of the prior turn" do
      chat.update!(ai_session: {"category" => "analytics", "awaiting" => "followup"})
      expect(Assistant::CategoryClassifier).to receive(:classify).with("queue Carl").and_return(:out_of_scope)

      described_class.new(chat: chat).call(message: "queue Carl")

      reply = chat.reload.messages.where(role: "assistant").last.content
      expect(reply).to eq(Assistant::PromptBuilder::OUT_OF_SCOPE_REPLY)
    end

    it "preserves a pending write awaiting across a read-lane aside" do
      chat.update!(ai_session: {"category" => "session_ops", "awaiting" => "confirmation"})
      allow(Assistant::CategoryClassifier).to receive(:classify).and_return(:analytics)

      desk = Assistant::DeskAgent.create_agent!(parent: chat)
      allow(desk).to receive(:ask).and_return(double(content: {"status" => "done", "message" => "All good today."}))
      allow_any_instance_of(described_class).to receive(:resolve_desk_chat).and_return(desk)

      described_class.new(chat: chat).call(message: "how's today going?")

      expect(chat.reload.ai_session).to eq({"category" => "session_ops", "awaiting" => "confirmation"})
    end
  end
end
