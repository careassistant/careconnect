# frozen_string_literal: true

require "rails_helper"

RSpec.describe "ReAct::Domain::Ports" do
  let(:tool_context) do
    ReAct::Domain::Ports::ToolContext.new(
      chat: Object.new, user: Object.new, agent_name: "tester", depth: 0
    )
  end

  describe ReAct::Domain::Ports::Tool do
    subject(:tool) { described_class.new }

    it "raises NotImplementedError on the abstract methods" do
      expect { tool.name }.to raise_error(NotImplementedError)
      expect { tool.description }.to raise_error(NotImplementedError)
      expect { tool.schema }.to raise_error(NotImplementedError)
      expect { tool.call(context: tool_context) }.to raise_error(NotImplementedError)
    end

    it "defaults confirmable? to false and allowed? to true" do
      expect(tool.confirmable?).to be(false)
      expect(tool.allowed?(tool_context)).to be(true)
    end

    it "answers delegation? false by default" do
      expect(ReAct::Domain::Ports::Tool.new.delegation?).to be(false)
    end

    it "answers elicitation? false and preflight nil by default" do
      expect(tool.elicitation?).to be(false)
      expect(tool.preflight({"anything" => "goes"})).to be_nil
    end
  end

  describe "a concrete tool" do
    let(:echo_tool_class) do
      Class.new(ReAct::Domain::Ports::Tool) do
        include Dry::Monads[:result]

        def name = "echo"
        def description = "Echoes its input back."
        def schema = {text: {type: "string", required: true}}

        # context: must keep its real name — it is the tool-port keyword
        # contract exercised by the call site below.
        def call(context:, text:) # rubocop:disable Lint/UnusedMethodArgument
          Success("echo: #{text}")
        end
      end
    end
    let(:tool) { echo_tool_class.new }

    it_behaves_like "a ReAct tool port"

    it "returns Success payloads that become Observation(success: true)" do
      expect(tool.call(context: tool_context, text: "hi")).to eq(Dry::Monads::Success("echo: hi"))
    end

    it "builds a readable confirm message from name+args by default" do
      expect(tool.confirmation_message(text: "hi")).to eq("Echo (text: hi) — confirm?")
    end

    it "drops the parenthetical when there are no args" do
      expect(tool.confirmation_message({})).to eq("Echo — confirm?")
    end
  end

  describe ReAct::Domain::Ports::ToolContext do
    it "requires a non-blank agent name and non-negative depth" do
      expect(tool_context.agent_name).to eq("tester")
      expect do
        ReAct::Domain::Ports::ToolContext.new(chat: nil, user: nil, agent_name: "", depth: 0)
      end.to raise_error(Dry::Struct::Error)
    end

    it "defaults tool_call and run_at to nil" do
      context = described_class.new(chat: :chat, user: :user, agent_name: "a", depth: 0)
      expect(context.tool_call).to be_nil
      expect(context.run_at).to be_nil
    end

    it "carries an opaque tool_call and a float run_at" do
      context = described_class.new(
        chat: :chat, user: :user, agent_name: "a", depth: 0, tool_call: :row, run_at: 12.5
      )
      expect(context.tool_call).to eq(:row)
      expect(context.run_at).to eq(12.5)
    end
  end

  describe ReAct::Domain::Ports::ChatSession do
    it "declares the two-session-method boundary" do
      session = described_class.new
      expect { session.first_or_continue }.to raise_error(NotImplementedError)
      expect { session.continue }.to raise_error(NotImplementedError)
    end
  end

  describe ReAct::Domain::Ports::ConfirmationGate do
    it "declares the pure decision method" do
      expect do
        described_class.new.decision(action: nil, tool: nil, policy: nil)
      end.to raise_error(NotImplementedError)
    end
  end

  describe ReAct::Domain::Ports::InterruptSignal do
    it "declares status and acquire" do
      signal = described_class.new
      expect { signal.status }.to raise_error(NotImplementedError)
      expect { signal.acquire }.to raise_error(NotImplementedError)
    end
  end
end
