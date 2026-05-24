# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAskJob do
  let(:chat) { create(:assistant_chat) }
  let(:account) { chat.account }
  let(:organization) { account.current_tenant }

  before do
    # Ensure the chat is reachable via account.chats; assistant_chat factory wires this.
    chat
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
end
