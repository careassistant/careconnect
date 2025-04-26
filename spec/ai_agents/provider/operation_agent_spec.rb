# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::OperationAgent, type: :agent do
  let(:operation_agent) { described_class.new(conversation: conversation) }
  let(:assistant) { operation_agent.assistant }
  let!(:conversation) { create(:conversation_record, :with_account) }

  around(:each, :april_8_2025) do |example|
    travel_to(Time.zone.parse("April 8 2025 9am")) do
      example.run
    end
  end

  describe "#customer_query_string_fields" do
    it "returns a sentence of query string fields" do
      expect(operation_agent.customer_query_string_fields).to eq("Customer code, Name, Address, Mobile number, and Email")
    end
  end

  describe "#customer_manage_string_fields" do
    it "returns a sentence of manage string fields" do
      expect(operation_agent.customer_manage_string_fields).to eq("Birthday, Age, Name, Address, Mobile number, and Email")
    end
  end

  describe "#instructions" do
    it "returns the correct instructions" do
      expect(operation_agent.instructions).to include("You are an AI Business Operation Assistant")
    end
  end

  context "deepseek", :deepseek, :april_8_2025, type: :llm_chat, vcr: {match_requests_on: %i[method uri]} do
    describe "Customer record procedure" do
      let!(:account) { create(:account) }
      let!(:org) { account.organizations.first }
      let!(:pros) { create_list(:provider_profile, 2) }

      context "when adding a new customer" do
        let(:customer) { build(:customer_record) }
        let(:created_customer) { Customer::Record.last }

        it "creates a new customer record", :public_activity do
          expect do
            llm_chat("add new customer #{customer.full_name}, 43, +639471398988")
            llm_chat("save")
          end.to change(Customer::Record, :count).by(1)

          expect(conversation.owner.my_activities.where(key: 'customer_record.create')).to be_any
          expect(created_customer.activities.where(key: 'customer_record.create')).to be_any
        end
      end

      context "when updating a customer" do
        let!(:customer) { create(:customer_record, :fixed_code) }

        it "updates customer birthday and email", :public_activity do
          expect do
            llm_chat("update customer #{customer.full_name} birthday to jan 1 1980 and email to hello@world.com")
            customer.reload
          end.to change(customer, :birth_date).to(Date.parse("jan 1 1980"))
            .and change(customer, :email).to("hello@world.com")

          expect(
            customer.activities.where(
              key: 'customer_record.update',
              owner: conversation.owner
            )
          ).to be_any

          expect(conversation.owner.my_activities).to be_any
        end
      end

      context "when searching for a customer" do
        let!(:customer) do
          create(
            :customer_record,
            :fixed_code,
            created_at: 1.day.ago,
            birth_date: Date.parse("April 1, 1980")
          )
        end

        it "returns customer that was born 1980" do
          llm_chat("search customer that was born on 1980")
          expect(llm_assistant_response).to include(customer.code)
          llm_chat("search customer that was born on April 1, 1980")
          expect(llm_assistant_response).to include(customer.code)
        end

        it "returns customer that was created this week" do
          llm_chat("search customer that was created this week")
          expect(llm_assistant_response).to include(customer.code)
        end
      end
    end

    describe "Customer queue management procedure" do
      let!(:account) { create(:account) }
      let!(:org) do
        account.organizations.first.tap do |org|
          org.working_hours.setup_default_working_hours
        end
      end
      let!(:pros) { create_list(:provider_profile, 2) }

      context "when queueing a customer" do
        context "with new customer to any pro" do
          let(:customer) { build(:customer_record) }

          it "queue customer to org" do
            expect do
              llm_chat("queue customer #{customer.full_name}")
              llm_chat("born on april 1 1980, address catmon malolos bulacan")
              llm_chat("yes")
              org.reload
            end.to change(Customer::Record, :count).by(1)
              .and change(org.events.list, :count).by(1)
          end
        end

        context "with new customer to specific pro" do
          let(:customer) { build(:customer_record) }
          let(:pro) { create(:provider_profile, :fixed_code, name: "Brian Jerde DC") }

          it "queue customer to pro" do
            expect do
              llm_chat("queue customer #{customer.full_name} to #{pro.full_name}")
              llm_chat("42, address catmon malolos bulacan")
              llm_chat("yes")
            end.to change(Customer::Record, :count).by(1)
              .and change(pro.events.list, :size).by(1)
          end
        end

        context "with queued customer to any pro" do
          let!(:customer) { create(:customer_record, :fixed_code) }
          let!(:pro) { create(:provider_profile, :fixed_code, name: "Brian Jerde DC") }

          let!(:booked_customer_any_pro) do
            create(:calendar_event, :queued_customer, customer: customer, owner: org)
          end

          it "queued customer to a pro" do
            expect(booked_customer_any_pro.customer).to eq(customer)
            expect(booked_customer_any_pro.owner).to eq(org)
            expect do
              llm_chat("queue customer #{customer.full_name} to #{pro.full_name}")
              llm_chat("yes")
              booked_customer_any_pro.reload
            end.to change(booked_customer_any_pro, :owner).to(pro)
          end
        end

        context "with queued customer to specific pro" do
          let!(:customer) { create(:customer_record, :fixed_code) }
          let!(:pro) { create(:provider_profile, :fixed_code, name: "Brian Jerde DC") }

          let!(:booked_customer_to_pro) do
            create(:calendar_event, :queued_customer, customer: customer, owner: pro)
          end

          it "queue customer to any pro" do
            expect(booked_customer_to_pro.customer).to eq(customer)
            expect(booked_customer_to_pro.owner).to eq(pro)
            expect do
              llm_chat("queue customer #{customer.full_name} to any pro")
              booked_customer_to_pro.reload
            end.to change(booked_customer_to_pro, :owner).to(org)
          end
        end

        context "when organization has no working hours specified" do
          let(:customer) { build(:customer_record) }

          before { org.working_hours.delete_all }

          it "fails to queue customer to org" do
            expect do
              llm_chat("queue customer #{customer.full_name}")
              llm_chat("born on april 1 1980, address catmon malolos bulacan, 09471398999")
              llm_chat("yes")
            end.to change(Customer::Record, :count).by(1)
            expect(org.events.list).to be_empty
          end
        end
      end

      context "when serving queued customer to any pro" do
        let!(:customer) { create(:customer_record, :fixed_code, name: "Gov. Richelle Kuhlman") }
        let!(:pro) { create(:provider_profile, :fixed_code, name: "Brian Jerde DC") }
        let!(:pros) { nil }

        let!(:booked_customer_to_any_pro) do
          create(:calendar_event, :queued_customer, id: 1, customer: customer, owner: org)
        end

        it "serves the customer to available pro" do
          expect do
            llm_chat("serve customer #{customer.full_name}")
            llm_chat("haircut")
            booked_customer_to_any_pro.reload
          end.to change(booked_customer_to_any_pro, :owner)
            .and change(booked_customer_to_any_pro, :status_in_session?).to(be_truthy)
            .and change(booked_customer_to_any_pro, :title).to(eq("haircut"))
        end
      end

      context "when ending in session customer" do
        let!(:customer) { create(:customer_record, :fixed_code, name: "Gov. Richelle Kuhlman") }
        let!(:pro) { create(:provider_profile, :fixed_code, name: "Brian Jerde DC") }
        let!(:pros) { nil }

        let!(:booked_customer_to_pro) do
          create(
            :calendar_event,
            :queued_customer,
            id: 1,
            customer: customer,
            owner: pro,
            starts_at: 2.minutes.ago
          ).tap(&:status_in_session!)
        end

        it "ends the in session customer" do
          expect do
            llm_chat("end session #{customer.full_name}")
            booked_customer_to_pro.reload
          end.to change(booked_customer_to_pro, :status_occured?).to(be_truthy)
        end
      end
    end
  end
end
