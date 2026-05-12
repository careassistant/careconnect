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

        it { is_expected.to be_routed }
      end

      context "when message is a structured start session (has Queue ID #Q... present)" do
        let(:message) { "start a Haircut session with Joey #Q3Y9iM" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.to be_routed }
      end

      context "when message is a walk-in with a pro code (#P... present but no queue ID)" do
        let(:message) { "start a Haircut session with juan for Qen Empaces #P23NQ" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.to be_routed }
      end

      context "when message is a walk-in with a customer code (#C... present but no queue ID)" do
        let(:message) { "start haircut session for #CZ78J" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it { is_expected.to be_routed }
      end

      # Round-3 audit GAP-08: previous regex `/#(?![PC])[A-Za-z0-9]{4,}/i` accepted
      # any hash code that wasn't #P or #C as a "queue ID", causing #R..., #T..., etc.
      # to suppress walk-in detection. The corrected regex matches only #Q... codes.
      # Walk-ins are now routed through the deterministic walk_in_execute path.

      context "when message is a walk-in with a non-Queue, non-PC hash code (#R...)" do
        let(:message) { "start a session for Maria #R1234" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it "is treated as a walk-in" do
          expect(router).to be_routed
        end
      end

      context "when message is a walk-in with a non-Queue hash code (#T...)" do
        let(:message) { "start session for Pedro #T1234" }

        before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

        it "is treated as a walk-in" do
          expect(router).to be_routed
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

    describe "#execute (walk-in)" do
      let(:message) { "start a Haircut session with juan for Qen Empaces #P23NQ" }

      before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

      it "orchestrates Customer then Calendar tools" do
        customer_response = {
          status: "done",
          message: "Customer juan created",
          data: {type: "customer", toon: "customer:\n  code: C1234\n  full_name: juan"}
        }.to_json

        customer_tool = instance_double(Customer::SubAgentTool)
        allow(Customer::SubAgentTool).to receive(:new)
          .with(chat: chatai)
          .and_return(customer_tool)
        allow(customer_tool).to receive(:execute)
          .with(query: /Find Customer juan.*\[walk-in\]/m, query_state: "initialise")
          .and_return(customer_response)

        calendar_tool = instance_double(Calendar::SubAgentTool)
        allow(Calendar::SubAgentTool).to receive(:new)
          .with(chat: chatai)
          .and_return(calendar_tool)
        allow(calendar_tool).to receive(:execute)

        expect(calendar_tool).to receive(:execute).with(
          query: "Queue C1234 and immediately start a Haircut session with P23NQ",
          query_state: "initialise"
        )
        router.routed?
        router.execute
      end

      it "uses customer code from message directly when present" do
        router_with_code = described_class.new(chatai, "start haircut session for #CZ78J")
        allow(IntentClassifier).to receive(:classify).and_return(confident_result)

        calendar_tool = instance_double(Calendar::SubAgentTool)
        allow(Calendar::SubAgentTool).to receive(:new)
          .with(chat: chatai)
          .and_return(calendar_tool)
        allow(calendar_tool).to receive(:execute)

        expect(calendar_tool).to receive(:execute).with(
          query: "Queue CZ78J and immediately start a haircut session",
          query_state: "initialise"
        )
        router_with_code.routed?
        router_with_code.execute
      end

      context "when customer name cannot be extracted" do
        let(:message) { "start a session" }

        it "returns an error message without calling Calendar" do
          router.routed?
          expect(Calendar::SubAgentTool).not_to receive(:new)
          expect(chatai).to receive(:add_message).with(
            role: :assistant,
            content: /I need a customer name or code/
          )
          router.execute
        end
      end

      context "when Customer sub-agent returns non-done status" do
        before do
          customer_response = {status: "unfulfilled", message: "Not found"}.to_json
          customer_tool     = instance_double(Customer::SubAgentTool)
          allow(Customer::SubAgentTool).to receive(:new)
            .with(chat: chatai)
            .and_return(customer_tool)
          allow(customer_tool).to receive(:execute).and_return(customer_response)
        end

        it "returns an error message without calling Calendar" do
          router.routed?
          expect(Calendar::SubAgentTool).not_to receive(:new)
          expect(chatai).to receive(:add_message).with(
            role: :assistant,
            content: /Could not find or create a customer/
          )
          router.execute
        end
      end
    end

    describe "walk-in message parsing" do
      before { allow(IntentClassifier).to receive(:classify).and_return(confident_result) }

      it "extracts service from message" do
        router = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces #P23NQ")
        router.routed?
        expect(router.send(:extract_service)).to eq("Haircut")
      end

      it "extracts provider code from message" do
        router = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces #P23NQ")
        router.routed?
        expect(router.send(:extract_provider_code)).to eq("P23NQ")
      end

      it "extracts customer code from message" do
        router = described_class.new(chatai, "start haircut session for #CZ78J")
        router.routed?
        expect(router.send(:extract_customer_code_from_message)).to eq("CZ78J")
      end

      it "extracts customer name with 'with X for Y' pattern" do
        router = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces #P23NQ")
        router.routed?
        expect(router.send(:extract_customer_name)).to eq("juan")
      end

      it "extracts customer name with 'for X' pattern" do
        router = described_class.new(chatai, "start a Haircut session for Qen Empaces #P23NQ")
        router.routed?
        expect(router.send(:extract_customer_name)).to eq("Qen Empaces")
      end

      it "extracts customer name from bare message via fallback" do
        router = described_class.new(chatai, "start haircut session juan")
        router.routed?
        expect(router.send(:extract_customer_name)).to eq("juan")
      end

      it "returns nil for provider code when none present" do
        router = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces")
        router.routed?
        expect(router.send(:extract_provider_code)).to be_nil
      end

      it "extracts customer code from toon data in response" do
        router   = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces #P23NQ")
        router.routed?
        response = {
          status: "done",
          message: "Customer juan created",
          data: {type: "customer", toon: "customer:\n  code: CA1B2\n  full_name: juan"}
        }.to_json
        expect(router.send(:extract_code_from_customer_response, response)).to eq("CA1B2")
      end

      it "falls back to extracting customer code from message text" do
        router   = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces #P23NQ")
        router.routed?
        response = {
          status: "done",
          message: "Customer C9876 created successfully"
        }.to_json
        expect(router.send(:extract_code_from_customer_response, response)).to eq("C9876")
      end

      it "returns nil for customer code when response is not done" do
        router   = described_class.new(chatai, "start a Haircut session with juan for Qen Empaces #P23NQ")
        router.routed?
        response = {status: "unfulfilled", message: "err"}.to_json
        expect(router.send(:extract_code_from_customer_response, response)).to be_nil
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
