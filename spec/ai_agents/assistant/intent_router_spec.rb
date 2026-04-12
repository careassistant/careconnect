# frozen_string_literal: true

require "rails_helper"

module Assistant
  RSpec.describe IntentRouter do
    let!(:account) { create(:account) }
    let(:chatai) { Assistant::ChatAI.find_or_create_by!(account: account) }
    let(:message) { "show waiting list" }
    let(:confident_result) do
      IntentClassifier::Result.new(domain: :calendar, score: 0.85, margin: 0.15, confident?: true)
    end
    let(:low_confidence_result) do
      IntentClassifier::Result.new(domain: :calendar, score: 0.60, margin: 0.05, confident?: false)
    end

    before do
      Current.account      = account
      Current.organization = Organization.current
    end

    subject(:router) { described_class.new(chatai, message) }

    describe "#routed?" do
      context "when classification is confident and domain is MoE-eligible" do
        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.to be_routed }
      end

      context "when classification is not confident" do
        before { allow(IntentClassifier).to receive(:classify).and_return(low_confidence_result) }

        it { is_expected.not_to be_routed }
      end

      context "when domain is not MoE-eligible (customer)" do
        before do
          result = IntentClassifier::Result.new(domain: :customer, score: 0.90, margin: 0.20, confident?: true)
          allow(IntentClassifier).to receive(:classify).and_return(result)
        end

        it { is_expected.not_to be_routed }
      end

      context "when domain is not MoE-eligible (provider)" do
        before do
          result = IntentClassifier::Result.new(domain: :provider, score: 0.90, margin: 0.20, confident?: true)
          allow(IntentClassifier).to receive(:classify).and_return(result)
        end

        it { is_expected.not_to be_routed }
      end

      context "when there is an active sub-agent conversation" do
        before do
          allow(IntentClassifier).to receive(:classify).and_return(confident_result)
          child = create_child_chat_with_status("need feedback")
          allow(chatai).to receive(:children).and_return([child])
        end

        it { is_expected.not_to be_routed }
      end

      context "when there is a sub-agent in waiting_confirmation state" do
        before do
          allow(IntentClassifier).to receive(:classify).and_return(confident_result)
          child = create_child_chat_with_status("waiting confirmation")
          allow(chatai).to receive(:children).and_return([child])
        end

        it { is_expected.not_to be_routed }
      end

      context "when no children have active conversations" do
        before do
          allow(IntentClassifier).to receive(:classify).and_return(confident_result)
          allow(chatai).to receive(:children).and_return([])
        end

        it { is_expected.to be_routed }
      end
    end

    describe "#execute" do
      before do
        allow(IntentClassifier).to receive(:classify).and_return(confident_result)
        allow(chatai).to receive(:children).and_return([])
        router.routed? # prime @classification
      end

      it "calls execute on the Calendar::SubAgentTool with the message" do
        tool_double = instance_double(Calendar::SubAgentTool)
        allow(Calendar::SubAgentTool).to receive(:new).with(chat: chatai).and_return(tool_double)
        allow(tool_double).to receive(:execute).and_return(nil)

        expect(tool_double).to receive(:execute).with(query: message, query_state: "initialise")
        router.execute
      end

      it "logs the routing decision" do
        tool_double = instance_double(Calendar::SubAgentTool)
        allow(Calendar::SubAgentTool).to receive(:new).and_return(tool_double)
        allow(tool_double).to receive(:execute)

        expect(Rails.logger).to receive(:info).with(/\[MoE\] path=moe domain=calendar/)
        router.execute
      end
    end

    private

    def create_child_chat_with_status(status)
      child          = instance_double(Assistant::Chat)
      message_double = instance_double(
        Assistant::Message,
        content_raw: {"status" => status},
        content: nil
      )
      messages_scope = double("messages_scope")
      allow(child).to receive(:assistant_messages).and_return(messages_scope)
      allow(messages_scope).to receive(:by).with("assistant").and_return(messages_scope)
      allow(messages_scope).to receive(:order).with(:id).and_return([message_double])
      child
    end
  end
end
