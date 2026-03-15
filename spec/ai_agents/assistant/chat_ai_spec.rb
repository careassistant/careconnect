# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::ChatAI, type: :model do
  let!(:account) { create(:account) }
  let!(:ai_models) do
    [
      Assistant::AIModel.create!(model_id: "mistral-small-latest", provider: "mistral", name: "Mistral Small"),
      Assistant::AIModel.create!(model_id: "mistral-medium-2505", provider: "mistral", name: "Mistral Medium")
    ]
  end
  let(:chat) { Assistant::ChatAI.create!(assistant_ai_model: ai_models.first, account: account, agent: described_class.name) }

  describe ".chat_kwargs" do
    it "uses mistral-small-latest model" do
      expect(described_class.chat_kwargs[:model]).to eq("mistral-large-latest")
    end

    it "uses mistral provider" do
      expect(described_class.chat_kwargs[:provider]).to eq(:mistral)
    end

    it "assumes model exists" do
      expect(described_class.chat_kwargs[:assume_model_exists]).to be true
    end
  end

  describe ".schema" do
    it "uses the Response schema" do
      expect(described_class.schema).to eq(Assistant::ChatAI::Response)
    end
  end

  describe described_class::Response do
    subject(:properties) { described_class.properties }

    it "defines status field" do
      expect(properties).to have_key(:status)
    end

    it "defines message field" do
      expect(properties).to have_key(:message)
    end

    it "defines data field" do
      expect(properties).to have_key(:data)
    end

    it "defines data.type field" do
      expect(properties[:data][:properties]).to have_key(:type)
    end

    it "defines data.toon field" do
      expect(properties[:data][:properties]).to have_key(:toon)
    end
  end

  describe ".tools" do
    it "defines a tools block" do
      expect(described_class.tools).to be_a(Proc)
    end
  end

  describe "instructions" do
    it "includes routing assistant directive" do
      expect(described_class.instructions).to include("routing assistant")
    end

    it "includes TOON prompt" do
      expect(described_class.instructions).to include("TOON")
    end

    it "includes provider sub-agent reference" do
      expect(described_class.instructions).to include(Provider.t(:term))
    end

    it "includes customer sub-agent reference" do
      expect(described_class.instructions).to include(Customer.t(:term))
    end

    it "includes calendar sub-agent reference" do
      expect(described_class.instructions).to include("Calendar sub-agent")
    end

    it "includes code format references" do
      instructions = described_class.instructions
      expect(instructions).to include(Provider.t(:code))
      expect(instructions).to include(Customer.t(:code))
      expect(instructions).to include(Calendar.t(:queue_id))
    end

    it "includes routing rules" do
      expect(described_class.instructions).to include("Routing rules")
    end

    it "includes multi-step workflow guidance" do
      expect(described_class.instructions).to include("Multi-step workflows")
    end
  end

  describe ".find_or_create_by!" do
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
        reset_messages!: nil,
        on_new_message: llm_chat,
        on_end_message: llm_chat,
        add_message: nil
      )
    end

    it "creates a new chat when none exists" do
      expect do
        described_class.find_or_create_by!(account: account)
      end.to change(Assistant::Chat, :count).by(1)
    end

    it "reuses an existing open chat for the same account" do
      first  = described_class.find_or_create_by!(account: account)
      second = described_class.find_or_create_by!(account: account)
      expect(second.id).to eq(first.id)
    end

    it "creates a new chat when existing one is closed" do
      existing = described_class.find_or_create_by!(account: account)
      existing.status_closed!

      new_chat = described_class.find_or_create_by!(account: account)
      expect(new_chat.id).not_to eq(existing.id)
    end

    it "sets the agent name on the chat" do
      agent_chat = described_class.find_or_create_by!(account: account)
      expect(agent_chat.agent).to eq(described_class.name)
    end

    it "associates the chat with the account" do
      agent_chat = described_class.find_or_create_by!(account: account)
      expect(agent_chat.account).to eq(account)
    end
  end

  describe 'mistral_ai', :mistral_ai, type: :llm_chat, vcr: { tag: :xrerecord, match_requests_on: %i[method uri] } do
    context "when conversing with ai" do
      context "creating pro" do
        it "creates the provider/pro" do
          expect do
            ask('create new pro')
            ask('juan dela cruz. catmon, malolos bulacan. michael@example.com. 09471398999. 1980-01-01')
            ask('yes')
          end.to change(Provider::Profile, :count).by(1)
        end
      end

      context "updating pro" do
        let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }

        it "updates the pro" do
          expect do
            ask("search profile #{pro.full_name}")
            ask("update #{pro.full_name} birthday to nov 29 1980")
            ask("update first name to quinney")
            pro.reload
          end.to change(pro, :birth_date).to(eq(Chronic.parse("nov 29 1980").to_date))
            .and change(pro, :first_name).to(eq("Quinney"))
        end
      end

      context "creating new customer" do
        it "creates a new customer" do
          expect do
            ask('add customer')
            ask('juan dela cruz')
            ask('no')
            ask('yes')
          end.to change(Customer::Record.anonymous, :count).by(1)
        end
      end

      context "update existing customer" do
        let!(:customer) { create(:customer_record, :fixed_code) }

        it "updates the customer" do
          expect do
            ask("update customer #{customer.full_name} email to customer@example.com")
            customer.reload
          end.to change(customer, :email).to(eq('customer@example.com'))
        end
      end

      context "queue customer" do
        it "queue customer in the waiting list" do
          expect do
            ask("queue customer juan dela cruz")
          end.to change(Customer::Record.anonymous, :count).by(1)
            .and change(Calendar::Event.status_upcoming, :count).by(1)
        end
      end

      context "queue customer to a pro" do
        let!(:pro) { create(:provider_profile, :fixed_code) }

        it "queue customer in the waiting list" do
          expect do
            ask("queue customer john to #{pro.full_name}")
          end.to change(Customer::Record.anonymous, :count).by(1)
            .and change(Calendar::Event.status_upcoming, :count).by(1)
        end
      end

      context "start haircut session" do
        let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }
        let!(:customer) { waiting_customer_queue.customer }
        let(:to_owner) { Organization.current }
        let!(:waiting_customer_queue) do
          # NOTE: manually create the queued customer here
          # to_owner.events.queue.for(customer).queue_with_details(
          #   title: Customer.t(:appointment, name: customer.full_name)
          # ).tap { |event| event.save(context: :queue) }
          create(:calendar_event, :queued_customer, :fixed_queue_id)
        end

        it "starts the session for the waiting customer" do
          expect(waiting_customer_queue).to be_status_upcoming
          ask("start haircut session #{customer.full_name}")
          waiting_customer_queue.reload
          expect(waiting_customer_queue).to be_status_in_session
        end
      end

      context "finish session" do
        let!(:pro) { create(:provider_profile, :fixed_code, name: "qen empaces") }
        let!(:customer) { in_session.customer }
        let(:to_owner) { Organization.current }
        let!(:in_session) do
          # NOTE: manually create the queued customer here
          # to_owner.events.queue.for(customer).queue_with_details(
          #   title: Customer.t(:appointment, name: customer.full_name)
          # ).tap { |event| event.save(context: :queue) }
          create(:calendar_event, :in_session_customer, :fixed_queue_id, starts_at: 30.minutes.ago)
        end

        it "starts the session for the waiting customer" do
          expect(in_session).to be_status_in_session
          ask("finish session #{customer.full_name}")
          in_session.reload
          expect(in_session).to be_status_occured
        end
      end
    end
  end
end
