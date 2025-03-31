# frozen_string_literal: true

require "rails_helper"

RSpec.describe Provider::OperationAgent, type: :model do
  let(:operation_agent) { described_class.new }
  let(:assistant) { operation_agent.assistant }

  describe "#query_string_fields" do
    it "returns a sentence of query string fields" do
      expect(operation_agent.query_string_fields).to eq("Reference code, Name, Address, Mobile number, and Email")
    end
  end

  describe "#manage_string_fields" do
    it "returns a sentence of manage string fields" do
      expect(operation_agent.manage_string_fields).to eq("Birthday, Age, Name, Address, Mobile number, and Email")
    end
  end

  describe "#instructions", type: :llm_chat do
    let!(:account) { create(:account) }
    let!(:org) { account.organizations.first }
    let!(:pros) { create_list(:provider_profile, 2) }

    it "returns the correct instructions" do
      expect(operation_agent.instructions).to include("You are an AI Business Operation Assistant")
    end

    describe "Customer record procedure" do
      context "when create new customer" do
        let(:customer) { build(:customer_record) }

        it "creates a new customer record" do
          expect do
            llm_chat("add new customer #{customer.full_name}, 43, dakila malolos bulacan")
            llm_chat("yes")
            llm_chat("save")
          end.to change(Customer::Record, :count).by(1)
        end
      end

      context "when updating customer" do
        let!(:customer) { create(:customer_record, :fixed_code) }

        it "updates customer birthday and email" do
          expect do
            llm_chat("update customer #{customer.full_name} birthday to jan 1 1980 and email to hello@world.com")
            customer.reload
          end.to change(customer, :birth_date).to(Date.parse("jan 1 1980"))
            .and change(customer, :email).to("hello@world.com")
        end
      end

      xcontext "when search customer" do
        context "with name"
        context "with address"
        context "with birthday"
        context "with creation date"
      end
    end

    describe "Customer queue management procedure" do
      context "when queueing a customer to any pro" do
        context "with existing customer"
        context "with new customer"
      end

      context "when queueing a customer to a pro" do
        context "with existing queued customer"
      end

      context "when serving queued customer"

      context "when showing all available pro"

      context "when showing all queued customer"

      context "when ending in session customer"
    end
  end
end
