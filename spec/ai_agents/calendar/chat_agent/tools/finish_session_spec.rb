# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::FinishSession, type: :model do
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
    context "when finishing a valid session" do
      # starts_at must be in the past so ends_at (Time.zone.now) > starts_at passes validation
      let!(:in_session_event) do
        create(:calendar_event, :queued_customer, owner: pro, starts_at: 2.minutes.ago)
          .tap(&:status_in_session!)
      end

      it "changes the event status to occured" do
        tool.execute(queue_id: in_session_event.queue_id)
        expect(in_session_event.reload).to be_status_occured
      end

      it "sets the ends_at timestamp" do
        tool.execute(queue_id: in_session_event.queue_id)
        expect(in_session_event.reload.ends_at).to be_present
      end

      it "returns a session finished message" do
        result = tool.execute(queue_id: in_session_event.queue_id)
        expect(result.content).to include("Session finished")
        expect(result.content).to include(in_session_event.customer.full_name)
      end

      it "creates an activity record", :public_activity do
        expect { tool.execute(queue_id: in_session_event.queue_id) }
          .to change(PublicActivity::Activity, :count).by(1)
      end

      it "enqueues Calendar::CheckoutOrderJob with the booking id" do
        expect { tool.execute(queue_id: in_session_event.queue_id) }
          .to have_enqueued_job(Calendar::CheckoutOrderJob).with(event_booking_id: in_session_event.id)
      end

      it "returns data.toon containing both updated lists" do
        result  = tool.execute(queue_id: in_session_event.queue_id)
        payload = JSON.parse(result.content)
        expect(payload["status"]).to eq("done")
        expect(payload.dig("data", "type")).to eq("queue")
        expect(payload.dig("data", "toon")).to be_present
      end
    end

    context "when the event does not exist" do
      it "returns a halt with status unfulfilled" do
        result  = tool.execute(queue_id: "Q9999")
        payload = JSON.parse(result.content)
        expect(payload["status"]).to eq("unfulfilled")
      end
    end
  end
end
