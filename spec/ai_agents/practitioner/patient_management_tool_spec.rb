# frozen_string_literal: true

require "rails_helper"

RSpec.describe Practitioner::PatientManagementTool, type: :tool do
  let(:practitioner) { create(:practitioner_account, :with_organizations) }
  let(:tool) { described_class.new(practitioner: practitioner) }

  describe "#create_patient_record" do
    let(:valid_attributes) do
      {
        name: "John Doe",
        age: 30,
        address: "123 Main St",
        email: "john.doe@example.com",
        phone: "123-456-7890"
      }
    end

    context "with valid attributes" do
      it "creates a patient record and returns success message" do
        expect do
          result = tool.create_patient_record(**valid_attributes)
          expect(result).to include("Patient record created")
        end.to change(Patient::Record, :count).by(1)

        patient = Patient::Record.last
        expect(patient.name).to eq("John Doe")
        expect(patient.age).to eq(30)
        expect(patient.email).to eq("john.doe@example.com")
        expect(patient.msisdn).to eq("123-456-7890")
        expect(patient.full_address).to eq("123 main st, PH")
      end
    end

    context "with invalid attributes" do
      it "returns an error message" do
        expect do
          result = tool.create_patient_record(**valid_attributes, name: nil, address: nil)
          expect(result).to include("Invalid First name can't be blank")
        end.not_to change(Patient::Record, :count)
      end
    end
  end
end
