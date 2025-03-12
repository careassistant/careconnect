# frozen_string_literal: true
module AI
  module Tools
    class PatientManagementTool
      extend Langchain::ToolDefinition

      define_function :create_patient_record, description: "Creates a new patient record" do
        property :name, type: "string", description: "Patient's full name", required: true
        property :age, type: "number", description: "Patient's age", required: false
        property :email, type: "string", description: "Patient's email", required: false
        property :phone, type: "string", description: "Patient's mobile number", required: false
        property :address, type: "string", description: "Patient's full address", required: false
      end

      def create_patient_record(name:, age:, email: nil, phone: nil, address:)
      end
    end
  end
end
