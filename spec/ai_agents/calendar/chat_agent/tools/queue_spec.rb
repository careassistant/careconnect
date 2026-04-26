# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::ChatAgent::Tools::Queue, type: :model do
  let!(:account) { create(:account) }
  let!(:org) { account.organizations.first }
  let!(:pros) { create_list(:provider_profile, 2) }
  let(:pro) { pros.first }
  let!(:customer) { create(:customer_record) }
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
    context "when queuing to any available provider" do
      it "creates a queued event" do
        expect { tool.execute(customer_code: customer.code) }
          .to change(Calendar::Event, :count).by(1)
      end

      it "returns a success message" do
        result = tool.execute(customer_code: customer.code)
        expect(result).to include("Success")
        expect(result).to include(customer.full_name)
      end

      it "assigns the event to the organization" do
        tool.execute(customer_code: customer.code)
        event = Calendar::Event.last
        expect(event.owner).to eq(org)
      end

      it "creates an activity record", :public_activity do
        expect { tool.execute(customer_code: customer.code) }
          .to change(PublicActivity::Activity, :count).by(1)
      end
    end

    context "when queuing to a specific provider" do
      it "assigns the event to the provider" do
        tool.execute(customer_code: customer.code, pro_code: pro.code)
        event = Calendar::Event.last
        expect(event.owner).to eq(pro)
      end

      it "returns a success message" do
        result = tool.execute(customer_code: customer.code, pro_code: pro.code)
        expect(result).to include("Success")
      end
    end

    context "success response data" do
      it "returns data.toon containing the queued event's queue ID" do
        result  = tool.execute(customer_code: customer.code)
        payload = JSON.parse(result)
        expect(payload["status"]).to eq("done")
        expect(payload.dig("data", "type")).to eq("queue")
        expect(payload.dig("data", "toon")).to be_present
        expect(payload.dig("data", "toon")).to match(/Q[A-Za-z0-9]+/)
      end
    end

    context "when customer is already queued" do
      let!(:existing_event) do
        create(:calendar_event, :queued_customer, owner: org, customer: customer)
      end

      it "re-assigns the existing event" do
        expect { tool.execute(customer_code: customer.code, pro_code: pro.code) }
          .not_to change(Calendar::Event, :count)
      end
    end

    context "when an unrecognised pro_code is provided" do
      # find_by returns nil for unknown code; the tool falls back to Organization.current
      it "still creates the event and assigns it to the organization" do
        expect { tool.execute(customer_code: customer.code, pro_code: "PZZZZ") }
          .to change(Calendar::Event, :count).by(1)
      end

      it "returns a success message" do
        result = tool.execute(customer_code: customer.code, pro_code: "PZZZZ")
        expect(result).to include("Success")
      end

      it "assigns the event to the organization as fallback owner" do
        tool.execute(customer_code: customer.code, pro_code: "PZZZZ")
        expect(Calendar::Event.last.owner).to eq(org)
      end
    end

    context "when the customer does not exist" do
      # The customer-not-found path returns a plain JSON String, not a Halt
      it "returns a failure message" do
        result = tool.execute(customer_code: "CZZZZ")
        expect(result).to include("Failure")
        expect(result).to include("does not exists")
      end

      it "returns status unfulfilled in the payload" do
        result  = tool.execute(customer_code: "CZZZZ")
        payload = JSON.parse(result)
        expect(payload["status"]).to eq("unfulfilled")
      end
    end

    context "when the event fails validation" do
      before do
        allow_any_instance_of(Calendar::Event).to receive(:valid?).and_return(false)
        allow_any_instance_of(Calendar::Event).to receive_message_chain(:errors, :full_messages, :to_sentence)
          .and_return("is invalid")
      end

      it "returns a failure message" do
        result = tool.execute(customer_code: customer.code)
        expect(result.content).to include("Failure")
      end

      it "returns status unfulfilled in the halt payload" do
        result  = tool.execute(customer_code: customer.code)
        payload = JSON.parse(result.content)
        expect(payload["status"]).to eq("unfulfilled")
      end
    end
  end
end
