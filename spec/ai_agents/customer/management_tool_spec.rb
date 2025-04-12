# frozen_string_literal: true

require "rails_helper"

module Customer
  RSpec.describe ManagementTool, type: :tool do
    let(:management_tool) { described_class.new(conversation: conversation) }
    let!(:account) { create(:account) }
    let!(:org) { account.organizations.first }
    let!(:pros) { create_list(:provider_profile, 2) }
    let(:pro) { pros.first }
    let!(:customer) { create(:customer_record) }
    let!(:conversation) { create(:conversation_record, owner: account) }

    let!(:working_hours) { org.working_hours }
    let(:timezone) { org.timezone }
    let(:holidays) { org.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date) }

    describe "#create" do
      let!(:customer) { build(:customer_record) }

      context "when valid attributes are provided" do
        it "creates a new customer record" do
          expect do
            management_tool.create(
              name: customer.name,
              age: customer.age,
              email: customer.email,
              phone: customer.msisdn
            )
          end.to change { Customer::Record.count }.by(1)
        end
      end

      context "when invalid attributes are provided" do
        it "returns an error message" do
          expect do
            management_tool.create(
              name: customer.name,
              age: customer.age,
              email: "invalidemail",
              phone: customer.msisdn
            )
          end.not_to change { Customer::Record.count }
        end
      end
    end

    describe "#search" do
      context "when search criteria match records" do
        subject(:search_code) { management_tool.search(code: customer.code) }
        subject(:search_name) { management_tool.search(name: customer.full_name) }
        subject(:search_address) { management_tool.search(address: customer.full_address) }
        subject(:search_email) { management_tool.search(email: customer.email) }
        subject(:search_phone) { management_tool.search(phone: customer.msisdn) }
        subject(:search_created) { management_tool.search(created_at: {date_start: customer.created_at.iso8601}) }
        subject(:search_birth_date) { management_tool.search(birth_date: customer.birth_date.iso8601) }

        it "returns matching customer records" do
          expect(search_code).to include(customer.code)
          expect(search_name).to include(customer.code)
          expect(search_address).to include(customer.code)
          expect(search_email).to include(customer.code)
          expect(search_phone).to include(customer.code)
          expect(search_created).to include(customer.code)
          expect(search_birth_date).to include(customer.code)
        end
      end

      context "when no search criteria match records" do
        let!(:customer) { build(:customer_record) }

        subject(:search_no_criteria) { management_tool.search }
        subject(:search_name) { management_tool.search(name: customer.first_name) }

        it "returns a no match message" do
          expect(search_no_criteria).to include("Please select the search criteria for seaching")
          expect(search_name).to include("No matching")
        end
      end
    end

    describe "#update" do
      context "when valid attributes are provided" do
        subject { management_tool.update(code: customer.code, name: "hello world") }

        it "updates the customer record" do
          expect(subject).to include("Hello World")
          expect(subject).to include(customer.code)
        end
      end

      context "when invalid attributes are provided" do
        subject { management_tool.update(code: "hello world") }

        it "returns an error message" do
          expect(subject).to include("Failure")
        end
      end
    end
  end
end
