# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::WaitingList, type: :model do
  let!(:account) { create(:account) }
  let!(:org) { account.organizations.first }
  let!(:pros) { create_list(:provider_profile, 2) }
  let(:pro) { pros.first }
  let(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let!(:working_hours) do
    org.working_hours.setup_default_working_hours
    org.working_hours
  end

  let(:timezone) { org.timezone }
  let(:holidays) { org.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date) }

  around do |example|
    WorkingHourSchedule::AvailableSchedule.new(
      working_hours: working_hours,
      timezone: timezone,
      holidays: holidays
    ).eval do
      travel_to WorkingHours.advance_to_working_time(Chronic.parse("9am", now: Time.zone.now)) do
        example.run
      end
    end
  end

  describe "#execute" do
    context "when there are queued customers" do
      let!(:queued_to_org) { create(:calendar_event, :queued_customer, owner: org) }
      let!(:queued_to_pro) { create(:calendar_event, :queued_customer, owner: pro) }

      it "shows all queued customers" do
        result = tool.execute
        # WaitingList passes success_header: '' so there is no "Success:" prefix
        expect(result).to include(queued_to_org.customer.code)
        expect(result).to include(queued_to_pro.customer.code)
      end

      it "filters by customer_code" do
        result = tool.execute(customer_code: queued_to_org.customer.code)
        expect(result).to include(queued_to_org.customer.full_name)
      end

      it "filters by customer_name" do
        result = tool.execute(customer_name: queued_to_pro.customer.full_name)
        expect(result).to include(queued_to_pro.customer.full_name)
      end
    end

    context "when there are no queued customers" do
      it "returns a failure message" do
        result = tool.execute
        expect(result).to include("Failure")
      end
    end

    context "when an unknown customer_code is given" do
      it "returns a Failure string referencing the customer_code value" do
        result = tool.execute(customer_code: "C-NOPE-1234")
        expect(result).to be_a(String).and start_with("Failure:")
        expect(result).to include("C-NOPE-1234")
      end
    end
  end
end
