# frozen_string_literal: true

require "rails_helper"

# WARN: Practitioner::Account doesn't have WorkingHourSchedule, this should just be now a user login account
xdescribe Practitioner::QueueManagementTool, type: :model do
  let(:practitioner) { create(:practitioner_account, :setup_default_working_hours) }
  let(:tool) { described_class.new(practitioner: practitioner) }

  describe "#queue_patient" do
    let(:patient) { create(:patient_record) }

    around(:example) do |example|
      travel_to Time.zone.now.at_beginning_of_week do
        example.run
      end
    end

    it "queue's a new event with valid details" do
      result = tool.queue_patient(
        patient_code: patient.code
      )
      expect(result).to include("Event created for practitioner")
      expect(practitioner.events.list.count).to eq(1)
      expect(practitioner.events.list.first.position).to eq(1)
    end
  end
end
