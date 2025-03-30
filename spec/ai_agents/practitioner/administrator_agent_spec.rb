# frozen_string_literal: true

require "rails_helper"

# WARN: Practitioner::Account doesn't have WorkingHourSchedule, this should just be now a user login account
xdescribe Practitioner::AdministratorAgent, type: :agent do
  let(:practitioner) { create(:practitioner_account, :with_organizations) }
  let(:agent) { described_class.new(practitioner: practitioner) }

  describe "#instructions" do
    it "includes the current time and time zone" do
      expect(agent.instructions).to include(Time.zone.now.to_s)
      expect(agent.instructions).to include(Time.zone.name)
    end

    it "includes the practitioner full name and ID" do
      expect(agent.instructions).to include(practitioner.full_name)
      expect(agent.instructions).to include(practitioner.hashid)
    end

    it "describes the responsibilities and procedures" do
      expect(agent.instructions).to include("Creating a patient record")
    end
  end

  describe "#tools" do
    it "includes the PatientManagementTool" do
      expect(agent.tools.first).to be_a(Practitioner::PatientManagementTool)
    end
  end
end
