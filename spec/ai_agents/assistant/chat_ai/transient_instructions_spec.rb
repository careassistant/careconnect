# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAI::TransientInstructions, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_model) do
    Assistant::AIModel.find_or_create_by!(
      model_id: "mistral-small-latest",
      provider: "mistral"
    ) do |m|
      m.name = "Mistral Small"
    end
  end

  let(:llm_chat) { instance_double(RubyLLM::Chat) }

  before do
    allow(RubyLLM).to receive(:chat).and_return(llm_chat)
    allow(llm_chat).to receive_messages(
      with_model: llm_chat,
      with_instructions: llm_chat,
      with_tools: llm_chat,
      with_temperature: llm_chat,
      with_schema: llm_chat,
      with_context: llm_chat,
      with_thinking: llm_chat,
      with_params: llm_chat,
      with_headers: llm_chat,
      reset_messages!: nil,
      on_new_message: llm_chat,
      on_end_message: llm_chat,
      add_message: nil
    )

    Assistant::ChatAI.instance_variable_set(:@transient_messages, nil)
  end

  after do
    Assistant::TransientSystemMessage.reset
  end

  # Helper: build an array of stubbed provider doubles
  def build_providers(count)
    Array.new(count) do |i|
      instance_double(
        "Provider::Profile",
        to_string_hash_chat: {"code" => "P#{i.to_s.rjust(4, "0")}", "name" => "Provider #{i}"}
      )
    end
  end

  # Helper: build an array of stubbed customer doubles (for in-session/waiting lists)
  def build_customers(count)
    Array.new(count) do |i|
      instance_double(
        "Customer::Record",
        to_string_hash_chat: {"code" => "C#{i.to_s.rjust(4, "0")}", "name" => "Customer #{i}"}
      )
    end
  end

  # Helper: build an array of stubbed calendar event doubles
  def build_events(count)
    Array.new(count) { instance_double("Calendar::Event", to_string_hash_chat: {"id" => _1}) }
  end

  describe ".find_or_create_by!" do
    subject(:chat) { Assistant::ChatAI.find_or_create_by!(account: account) }

    let(:providers) { build_providers(5) }
    let(:in_session_customers) { build_customers(3) }
    let(:waiting_customers) { build_customers(2) }
    let(:today_bookings) { build_events(10) }

    before do
      allow(Provider).to receive(:available_today).and_return(providers)
      allow(Calendar).to receive(:in_session_list).and_return(in_session_customers)
      allow(Calendar).to receive(:waiting_list).and_return(waiting_customers)
      allow(Calendar::Event).to receive(:list_today).and_return(today_bookings)
    end

    context "when all collections are within threshold" do
      it "creates a new chat record" do
        expect { chat }.to change(Assistant::Chat, :count).by(1)
      end

      it "sets available_providers_today on TransientSystemMessage" do
        chat
        expect(Assistant::TransientSystemMessage.available_providers_today)
          .to eq(providers.map(&:to_string_hash_chat))
      end

      it "sets customer_in_session_list on TransientSystemMessage" do
        chat
        expect(Assistant::TransientSystemMessage.customer_in_session_list)
          .to eq(in_session_customers.map(&:to_string_hash_chat))
      end

      it "sets customer_waiting_list on TransientSystemMessage" do
        chat
        expect(Assistant::TransientSystemMessage.customer_waiting_list)
          .to eq(waiting_customers.map(&:to_string_hash_chat))
      end

      it "persists a system message with the transient_system_messages key", :aggregate_failures do
        chat
        transient_msg = chat.assistant_messages.where(role: :system).find do |m|
          m.content&.include?("transient_system_messages")
        end
        expect(transient_msg).to be_present

        parsed = JSON.parse(transient_msg.content)
        expect(parsed["transient_system_messages"]).to contain_exactly(
          "available_providers_today",
          "customer_in_session_list",
          "customer_waiting_list"
        )
      end
    end

    context "when reusing an existing open chat" do
      let!(:existing_chat) { Assistant::ChatAI.find_or_create_by!(account: account) }

      before do
        Assistant::TransientSystemMessage.reset
      end

      it "returns the existing chat without creating a new one" do
        expect { Assistant::ChatAI.find_or_create_by!(account: account) }
          .not_to change(Assistant::Chat, :count)
      end

      it "repopulates TransientSystemMessage attributes but does not persist a new instruction" do
        chat2          = Assistant::ChatAI.find_or_create_by!(account: account)
        # Attributes are always re-populated (||= reassigns after reset)
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_present
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_present
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_present
        # No NEW transient_system_messages message is persisted (previously_new_record? is false)
        transient_msgs = chat2.assistant_messages.where(role: :system).select do |m|
          m.content&.include?("transient_system_messages")
        end
        expect(transient_msgs.size).to eq(1) # only the one from initial create
      end
    end

    context "when all collections exceed COLLECTION_THRESHOLD_COUNT" do
      let(:providers) { build_providers(21) }
      let(:in_session_customers) { build_customers(25) }
      let(:waiting_customers) { build_customers(30) }
      let(:today_bookings) { build_events(22) }

      it "creates the chat" do
        expect { chat }.to change(Assistant::Chat, :count).by(1)
      end

      it "does not set available_providers_today" do
        chat
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
      end

      it "does not set customer_in_session_list" do
        chat
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
      end

      it "does not set customer_waiting_list" do
        chat
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil
      end

      it "does not persist any transient_system_messages instruction" do
        chat
        transient_msg = chat.assistant_messages.where(role: :system).find do |m|
          m.content&.include?("transient_system_messages")
        end
        expect(transient_msg).to be_nil
      end
    end

    context "when providers exceed threshold but bookings are within threshold" do
      let(:providers) { build_providers(21) }
      let(:today_bookings) { build_events(5) }

      it "skips providers but still applies customer lists", :aggregate_failures do
        chat
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_present
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_present
      end
    end

    context "when bookings exceed threshold but providers are within threshold" do
      let(:providers) { build_providers(5) }
      let(:today_bookings) { build_events(21) }

      it "skips customer lists but still applies providers", :aggregate_failures do
        chat
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_present
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil
      end
    end
  end

  describe ".apply_transient_messages" do
    let(:providers) { build_providers(5) }
    let(:in_session_customers) { build_customers(3) }
    let(:waiting_customers) { build_customers(2) }
    let(:today_bookings) { build_events(5) }

    before do
      allow(Provider).to receive(:available_today).and_return(providers)
      allow(Calendar).to receive(:in_session_list).and_return(in_session_customers)
      allow(Calendar).to receive(:waiting_list).and_return(waiting_customers)
      allow(Calendar::Event).to receive(:list_today).and_return(today_bookings)
    end

    context "when narrowed to a single message" do
      before do
        Assistant::ChatAI.apply_transient_messages(:available_providers_today)
      end

      it "only applies the specified transient message" do
        chat = Assistant::ChatAI.find_or_create_by!(account: account)
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_present
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil

        transient_msg = chat.assistant_messages.where(role: :system).find do |m|
          m.content&.include?("transient_system_messages")
        end
        parsed        = JSON.parse(transient_msg.content)
        expect(parsed["transient_system_messages"]).to contain_exactly("available_providers_today")
      end
    end

    context "when narrowed to customer-related messages only" do
      before do
        Assistant::ChatAI.apply_transient_messages(:customer_in_session_list, :customer_waiting_list)
      end

      it "only applies the customer transient messages" do
        chat = Assistant::ChatAI.find_or_create_by!(account: account)
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_present
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_present

        transient_msg = chat.assistant_messages.where(role: :system).find do |m|
          m.content&.include?("transient_system_messages")
        end
        parsed        = JSON.parse(transient_msg.content)
        expect(parsed["transient_system_messages"]).to contain_exactly(
          "customer_in_session_list",
          "customer_waiting_list"
        )
      end
    end

    context "with an empty set of messages" do
      before do
        Assistant::ChatAI.apply_transient_messages
      end

      it "does not persist any transient instruction" do
        chat = Assistant::ChatAI.find_or_create_by!(account: account)
        expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
        expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
        expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil

        transient_msg = chat.assistant_messages.where(role: :system).find do |m|
          m.content&.include?("transient_system_messages")
        end
        expect(transient_msg).to be_nil
      end
    end
  end

  describe described_class::ApplySystemPrompt do
    subject(:service) { described_class.new(transient_messages: messages, **collections) }

    let(:chat_record) do
      chat = Assistant::Chat.new(assistant_ai_model: ai_model, account: account, agent: "Assistant::ChatAI")
      allow(chat).to receive(:previously_new_record?).and_return(previously_new)
      allow(chat).to receive(:with_instructions)
      chat
    end

    let(:messages) { %i[available_providers_today customer_in_session_list customer_waiting_list] }
    let(:providers) { build_providers(5) }
    let(:in_session_customers) { build_customers(3) }
    let(:waiting_customers) { build_customers(2) }
    let(:today_bookings) { build_events(10) }

    let(:collections) do
      {
        available_providers_today: providers,
        customer_in_session_list: in_session_customers,
        customer_waiting_list: waiting_customers,
        query_booking_list_today: today_bookings
      }
    end

    let(:previously_new) { true }

    describe "#call" do
      context "when chat is newly created and all collections are within threshold" do
        it "returns a Success wrapping the chat" do
          result = service.call(chat_record)
          expect(result).to be_a(Dry::Monads::Success)
          expect(result.value!).to eq(chat_record)
        end

        it "calls with_instructions on the chat with transient_system_messages JSON" do
          service.call(chat_record)
          expect(chat_record).to have_received(:with_instructions) do |json_string, append:|
            expect(append).to be(true)
            parsed = JSON.parse(json_string)
            expect(parsed["transient_system_messages"]).to contain_exactly(
              "available_providers_today",
              "customer_in_session_list",
              "customer_waiting_list"
            )
          end
        end

        it "sets all three TransientSystemMessage attributes" do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.available_providers_today)
            .to eq(providers.map(&:to_string_hash_chat))
          expect(Assistant::TransientSystemMessage.customer_in_session_list)
            .to eq(in_session_customers.map(&:to_string_hash_chat))
          expect(Assistant::TransientSystemMessage.customer_waiting_list)
            .to eq(waiting_customers.map(&:to_string_hash_chat))
        end
      end

      context "when the chat is not newly created" do
        let(:previously_new) { false }

        it "still sets TransientSystemMessage attributes" do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_present
        end

        it "does not call with_instructions" do
          service.call(chat_record)
          expect(chat_record).not_to have_received(:with_instructions)
        end
      end

      context "when transient_messages is empty" do
        let(:messages) { [] }

        it "does not call with_instructions" do
          service.call(chat_record)
          expect(chat_record).not_to have_received(:with_instructions)
        end

        it "does not set any TransientSystemMessage attributes" do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil
        end
      end

      context "when available_providers_today count exceeds threshold" do
        let(:providers) { build_providers(21) }

        it "skips available_providers_today but applies customer lists", :aggregate_failures do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_present
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_present
        end

        it "does not include available_providers_today in the instruction JSON" do
          service.call(chat_record)
          expect(chat_record).to have_received(:with_instructions) do |json_string, **|
            parsed = JSON.parse(json_string)
            expect(parsed["transient_system_messages"]).not_to include("available_providers_today")
          end
        end
      end

      context "when query_booking_list_today count exceeds threshold" do
        let(:today_bookings) { build_events(21) }

        it "skips customer lists but applies providers", :aggregate_failures do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_present
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil
        end

        it "does not include customer_in_session_list or customer_waiting_list in the instruction" do
          service.call(chat_record)
          expect(chat_record).to have_received(:with_instructions) do |json_string, **|
            parsed = JSON.parse(json_string)
            expect(parsed["transient_system_messages"]).not_to include("customer_in_session_list")
            expect(parsed["transient_system_messages"]).not_to include("customer_waiting_list")
          end
        end
      end

      context "when both providers and bookings exceed threshold" do
        let(:providers) { build_providers(21) }
        let(:today_bookings) { build_events(21) }

        it "sets no transient_system_messages and does not call with_instructions" do
          service.call(chat_record)
          expect(chat_record).not_to have_received(:with_instructions)
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil
        end
      end

      context "when only customer_in_session_list is in the transient messages" do
        let(:messages) { %i[customer_in_session_list] }

        it "sets both customer lists because they are grouped together", :aggregate_failures do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_present
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_present
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_nil
        end
      end

      context "when only customer_waiting_list is in the transient messages" do
        let(:messages) { %i[customer_waiting_list] }

        it "sets both customer lists because they are grouped together", :aggregate_failures do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_present
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_present
        end
      end

      context "when only available_providers_today is in the transient messages" do
        let(:messages) { %i[available_providers_today] }

        it "sets only available_providers_today", :aggregate_failures do
          service.call(chat_record)
          expect(Assistant::TransientSystemMessage.available_providers_today).to be_present
          expect(Assistant::TransientSystemMessage.customer_in_session_list).to be_nil
          expect(Assistant::TransientSystemMessage.customer_waiting_list).to be_nil
        end
      end
    end

    describe "#apply?" do
      subject(:apply) { service.apply?(message) }

      let(:messages) { %i[available_providers_today customer_in_session_list customer_waiting_list] }

      context "when the message is in the transient_messages list" do
        let(:message) { :available_providers_today }

        it { is_expected.to be(true) }
      end

      context "when the message is not in the transient_messages list" do
        let(:messages) { %i[available_providers_today] }
        let(:message) { :customer_waiting_list }

        it { is_expected.to be(false) }
      end
    end

    describe "#reasonable_collection_size?" do
      subject(:reasonable) { service.reasonable_collection_size?(collection) }

      context "when collection count is at the threshold" do
        let(:collection) { build_providers(20) }

        it { is_expected.to be(true) }
      end

      context "when collection count is under the threshold" do
        let(:collection) { build_providers(19) }

        it { is_expected.to be(true) }
      end

      context "when collection count is one over the threshold" do
        let(:collection) { build_providers(21) }

        it { is_expected.to be(false) }
      end

      context "when collection count is zero" do
        let(:collection) { [] }

        it { is_expected.to be(true) }
      end
    end
  end
end
