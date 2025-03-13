# frozen_string_literal: true

module AI
  module Tools
    class PatientManagementTool < BaseTool
      extend Langchain::ToolDefinition

      option :practitioner

      define_function :create_patient_record, description: "Creates a new patient record" do
        property :name, type: "string", description: "Patient's full name", required: true
        property :age, type: "integer", description: "Patient's age", required: false
        property :email, type: "string", description: "Patient's email", required: false
        property :phone, type: "string", description: "Patient's mobile number", required: false
        property :address, type: "string", description: "Patient's full address", required: false
      end

      def create_patient_record(name:, age:, address:, email: nil, phone: nil)
        patient = Patient::Record.new(
          name: name,
          age: age,
          email: email,
          msisdn: phone,
          full_address: address
        )

        if patient.valid? && patient.save
          "Patient record created #{patient.to_json(except: %i[id account_id])}"
        else
          "Invalid #{patient.errors.full_messages.to_sentence} "
        end
      end
    end
  end
end
