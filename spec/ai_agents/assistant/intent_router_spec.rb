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

      context "when there is an active sub-agent conversation (need feedback)" do
        before do
          allow(IntentClassifier).to receive(:classify).and_return(confident_result)
          create_child_with_active_message("need feedback")
        end

        it { is_expected.not_to be_routed }
      end

      context "when there is a sub-agent in waiting_confirmation state" do
        before do
          allow(IntentClassifier).to receive(:classify).and_return(confident_result)
          create_child_with_active_message("waiting confirmation")
        end

        it { is_expected.not_to be_routed }
      end

      context "when no children have active conversations" do
        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.to be_routed }
      end

      context "when message is a walk-in start session (no #code present)" do
        let(:message) { "start haircut session juan" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.not_to be_routed }
      end

      context "when message is a structured start session (has Queue ID #Q... present)" do
        let(:message) { "start a Haircut session with Joey #Q3Y9iM" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.to be_routed }
      end

      context "when message is a walk-in with a pro code (#P... present but no queue ID)" do
        let(:message) { "start a Haircut session with juan for Qen Empaces #P23NQ" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.not_to be_routed }
      end

      context "when message is a walk-in with a customer code (#C... present but no queue ID)" do
        let(:message) { "start haircut session for #CZ78J" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.not_to be_routed }
      end

      # Round-3 audit GAP-08: previous regex `/#(?![PC])[A-Za-z0-9]{4,}/i` accepted
      # any hash code that wasn't #P or #C as a "queue ID", causing #R..., #T..., etc.
      # to suppress walk-in detection. The corrected regex matches only #Q... codes.

      context "when message is a walk-in with a non-Queue, non-PC hash code (#R...)" do
        let(:message) { "start a session for Maria #R1234" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it "is treated as a walk-in (not routed via MoE)" do
          expect(router).not_to be_routed
        end
      end

      context "when message is a walk-in with a non-Queue hash code (#T...)" do
        let(:message) { "start session for Pedro #T1234" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it "is treated as a walk-in (not routed via MoE)" do
          expect(router).not_to be_routed
        end
      end
    end

    describe "#execute" do
      before do
        allow(IntentClassifier).to receive(:classify).and_return(confident_result)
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

    # Creates a real child chat and a message whose content_raw carries the given
    # status string. Uses insert to bypass acts_as_chat's before_save model
    # resolution (which rejects unknown test models). The message uses create!
    # so that before_save :assign_message_status writes to the status column,
    # enabling the DB-level WHERE status IN (...) query in active_conversation?.
    def create_child_with_active_message(status)
      now    = Time.current
      result = Assistant::Chat.insert(
        {parent_id: chatai.id, account_id: account.id, status: 0, created_at: now, updated_at: now},
        returning: [:id]
      )
      child  = Assistant::Chat.find(result.first["id"])
      child.assistant_messages.create!(
        role: :assistant,
        content_raw: {"status" => status, "message" => "active"}
      )
    end
  end
end
