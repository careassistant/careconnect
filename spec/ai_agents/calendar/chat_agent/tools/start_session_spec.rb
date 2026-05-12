# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::StartSession, type: :model do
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
    context "when starting a valid session" do
      let!(:queued_event) { create(:calendar_event, :queued_customer, owner: org) }

      it "changes the event status to in_session" do
        tool.execute(
          queue_id: queued_event.queue_id,
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        expect(queued_event.reload).to be_status_in_session
      end

      it "assigns the provider as owner" do
        tool.execute(
          queue_id: queued_event.queue_id,
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        expect(queued_event.reload.owner).to eq(pro)
      end

      it "sets the title to the professional service" do
        tool.execute(
          queue_id: queued_event.queue_id,
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        expect(queued_event.reload.title).to eq("Consultation")
      end

      it "returns a session started message" do
        result = tool.execute(
          queue_id: queued_event.queue_id,
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        expect(result.content).to include("Session started")
        expect(result.content).to include(queued_event.customer.full_name)
      end

      it "creates an activity record", :public_activity do
        expect do
          tool.execute(
            queue_id: queued_event.queue_id,
            pro_code: pro.code,
            professional_service: "Consultation"
          )
        end.to change(PublicActivity::Activity, :count).by(1)
      end

      it "enqueues Calendar::CreateOrderJob with the booking id" do
        expect do
          tool.execute(
            queue_id: queued_event.queue_id,
            pro_code: pro.code,
            professional_service: "Consultation"
          )
        end.to have_enqueued_job(Calendar::CreateOrderJob).with(event_booking_id: queued_event.id)
      end

      it "returns data.toon containing the updated waiting list" do
        result  = tool.execute(
          queue_id: queued_event.queue_id,
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        payload = JSON.parse(result.content)
        expect(payload["status"]).to eq("done")
        expect(payload.dig("data", "type")).to eq("queue")
        expect(payload.dig("data", "toon")).to be_present
      end
    end

    context "when no pro_code is given and an idle provider is available" do
      let!(:queued_event) { create(:calendar_event, :queued_customer, owner: org) }

      it "changes the event status to in_session" do
        tool.execute(
          queue_id: queued_event.queue_id,
          professional_service: "Consultation"
        )
        expect(queued_event.reload).to be_status_in_session
      end

      it "assigns an idle provider as owner" do
        tool.execute(
          queue_id: queued_event.queue_id,
          professional_service: "Consultation"
        )
        expect(queued_event.reload.owner).to be_a(Provider::Profile)
      end

      it "returns a session started message" do
        result = tool.execute(
          queue_id: queued_event.queue_id,
          professional_service: "Consultation"
        )
        expect(result.content).to include("Session started")
        expect(result.content).to include(queued_event.customer.full_name)
      end
    end

    context "when the provider is already in session" do
      let!(:existing_session) do
        create(:calendar_event, :in_session_customer, owner: pro)
      end

      let!(:queued_event) { create(:calendar_event, :queued_customer, owner: org) }

      it "returns a failure message" do
        result = tool.execute(
          queue_id: queued_event.queue_id,
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        expect(result.content).to include("Failure")
        expect(result.content).to include("in session")
      end
    end

    context "when the event does not exist" do
      it "returns a halt with status unfulfilled" do
        result  = tool.execute(
          queue_id: "Q9999",
          pro_code: pro.code,
          professional_service: "Consultation"
        )
        payload = JSON.parse(result.content)
        expect(payload["status"]).to eq("unfulfilled")
      end
    end
  end
end
