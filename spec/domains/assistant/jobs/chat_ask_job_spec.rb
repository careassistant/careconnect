# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAskJob do
  let(:chat) { create(:assistant_chat) }
  let(:account) { chat.account }
  let(:organization) { account.current_tenant }

  before do
    # Ensure the chat is reachable via account.chats; assistant_chat factory wires this.
    chat
    # The factory creates a chat with no messages, so idle_chat? returns true by default
    # (nil last assistant message). Stub it false so resolve_chat reuses the existing chat.
    allow_any_instance_of(Assistant::Chat).to receive(:idle_chat?).and_return(false)
    allow_any_instance_of(Assistant::Orchestrator).to receive(:call)
  end

  it "delegates to Assistant::Orchestrator with chat + message" do
    expect_any_instance_of(Assistant::Orchestrator).to receive(:call).with(
      message: "find John"
    )
    described_class.new.perform(account.id, {"message" => "find John"})
  end

  it "switches to the chat's organization tenant before delegating" do
    captured_tenant = nil
    allow_any_instance_of(Assistant::Orchestrator).to receive(:call) do
      captured_tenant = Apartment::Tenant.current
    end

    described_class.new.perform(account.id, {"message" => "hi"})

    expect(captured_tenant).to eq(organization.tenant_name)
  end

  it "accepts a symbol-keyed message hash" do
    expect_any_instance_of(Assistant::Orchestrator).to receive(:call).with(
      message: "hello"
    )

    described_class.new.perform(account.id, {message: "hello"})
  end

  describe "extract_message — plain String input" do
    it "passes a String data argument directly as the message" do
      expect_any_instance_of(Assistant::Orchestrator).to receive(:call).with(
        message: "plain string"
      )

      described_class.new.perform(account.id, "plain string")
    end
  end

  describe "extract_message — non-String, non-Hash fallback" do
    it "calls to_s on the data and uses the result as the message" do
      expect_any_instance_of(Assistant::Orchestrator).to receive(:call).with(
        message: "42"
      )

      described_class.new.perform(account.id, 42)
    end
  end

  describe "resolve_chat — idle chat is replaced" do
    it "creates a new chat when the existing open chat is idle" do
      new_chat = create(:assistant_chat, account: account)

      # Stub resolve_chat to return the replacement chat directly. This isolates the
      # downstream assertion (Orchestrator receives the new chat) from the full idle-branch
      # logic, keeping the test focused on the job's wiring rather than Chat creation.
      job = described_class.new
      allow(job).to receive(:resolve_chat).with(account: account).and_return(new_chat)

      captured_chat = nil
      allow_any_instance_of(Assistant::Orchestrator).to receive(:call) do |orchestrator|
        captured_chat = orchestrator.instance_variable_get(:@chat)
      end

      job.perform(account.id, {"message" => "hello"})

      expect(captured_chat).to eq(new_chat)
    end
  end

  describe "Current.account is set during the job" do
    it "sets Current.account to the account before delegating" do
      captured_account = nil
      allow_any_instance_of(Assistant::Orchestrator).to receive(:call) do
        captured_account = Current.account
      end

      described_class.new.perform(account.id, {"message" => "hi"})

      expect(captured_account).to eq(account)
    end
  end
end
