# frozen_string_literal: true

module AI
  module Tools
    class PatientManagementTool < BaseTool
      extend Langchain::ToolDefinition

      option :practitioner

      NEIGHBOR_DISTANCE_TOLERENACE = 0.23

      define_function :create_patient_record, description: "Creates a new patient record" do
        property :name, type: "string", description: "Patient's full name", required: true
        property :age, type: "integer", description: "Patient's age", required: false
        property :email, type: "string", description: "Patient's email", required: false
        property :phone, type: "string", description: "Patient's mobile number", required: false
        property :address, type: "string", description: "Patient's full address", required: false
      end

      define_function :search_patient_record, description: "Query patient's record" do
        property :query, type: "string", description: "query string that can identify a patient record", required: true
      end

      define_function :find_patient_record_by_date, description: "find a patient's record by date" do
        property :created_at,
          type: "string",
          description: "string date time in ISO8601 format, query when the patient was created",
          required: false
        property :updated_at,
          type: "string",
          description: "string date time in ISO8601 format, query when the patient last updated",
          required: false
        property :birth_date,
          type: "string",
          description: "string date time in ISO8601 format, query when the patient last updated",
          required: false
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
          "Patient record created #{patient}"
        else
          "Invalid #{patient.errors.full_messages.to_sentence} "
        end
      end

      def search_patient_record(query:)
        patients = Patient::Record.search_vector(query)
        return "No matching patient's record found" if patients.blank?

        patients_output(patients, query)
      end

      def find_patient_record_by_date(created_at: nil, updated_at: nil, birth_date: nil)
        patients = Patient::Record.browse
        if birth_date.present?
          birthday       = Date.parse(birth_date)
          birthday_query = patients.where(birth_date: birthday)

          if birthday.month == 1 && birthday.day == 1
            birthday_query = birthday_query.or(patients.where(birth_date: birthday.all_year))
          elsif birthday.day == 1
            birthday_query = birthday_query.or(patients.where(birth_date: birthday.all_month))
          end

          patients = birthday_query
        end

        patients = patients.where(created_at: Time.zone.parse(created_at).all_day) if created_at.present?
        patients = patients.where(updated_at: Time.zone.parse(updated_at).all_day) if updated_at.present?

        patients_output(patients, [created_at, updated_at, birth_date].compact.join(" "))
      end

      def patients_output(patients, query)
        return "No matching patient's record found" if patients.blank?

        output = patients.filter_map do |patient|
          next if patient.respond_to?(:neighbor_distance) && patient.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

          patient.to_s
        end.join("\n\n")

        return "No matching patient's record found" if output.blank?

        [
          "Patients found for #{query}:\n",
          output
        ].join("\n")
      end
    end
  end
end
