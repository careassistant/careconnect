# frozen_string_literal: true

module AI
  module Tools
    class PatientManagementTool < BaseTool
      extend Langchain::ToolDefinition

      option :practitioner

      NEIGHBOR_DISTANCE_TOLERENACE = 0.20

      define_function :create_patient_record, description: "Creates a new patient record" do
        property :name,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:full_name)}",
          required: true
        property :age,
          type: "integer",
          description: "Patient's #{Patient::Record.human_attribute_name(:age)}",
          required: false
        property :email,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:email)}",
          required: false
        property :phone,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:msisdn)}",
          required: false
        property :address,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:full_address)}",
          required: false
      end

      define_function :search_patient_record, description: "Query patient's record" do
        property :query,
          type: "string",
          description: "query string that can identify a patient record",
          required: false

        property :code,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:code)}",
          required: false

        property :created_at,
          type: "string",
          description: "string date time in ISO8601 format, query when the patient's #{Patient::Record.human_attribute_name(:created_at)}",
          required: false
        property :updated_at,
          type: "string",
          description: "string date time in ISO8601 format, query when the patient's #{Patient::Record.human_attribute_name(:updated_at)}",
          required: false
        property :birth_date,
          type: "string",
          description: "string date time in ISO8601 format, query when was the patient's #{Patient::Record.human_attribute_name(:birth_date)}",
          required: false
      end

      define_function :select_patient_record, description: "Select current patient's record" do
        property :code,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:code)}",
          required: true
      end

      define_function :update_patient_record, description: "Update patien'ts record" do
        property :code,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:code)}",
          required: true

        property :name,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:full_name)}",
          required: true
        property :age,
          type: "integer",
          description: "Patient's #{Patient::Record.human_attribute_name(:age)}",
          required: false
        property :email,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:email)}",
          required: false
        property :phone,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:msisdn)}",
          required: false
        property :address,
          type: "string",
          description: "Patient's #{Patient::Record.human_attribute_name(:full_address)}",
          required: false
        property :birth_date,
          type: "string",
          description: "string date time in ISO8601 format, Patient's #{Patient::Record.human_attribute_name(:birth_date)}",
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
          "Patient record created #{patient.to_string_ai}"
        else
          "Invalid #{patient.errors.full_messages.to_sentence} "
        end
      end

      def search_patient_record(query: nil, code: nil, created_at: nil, updated_at: nil, birth_date: nil)
        patients = Patient::Record.browse
        return "Please select the search criteria for seaching patient's record" if [
          query,
          code,
          created_at,
          updated_at,
          birth_date
        ].compact.blank?

        if [created_at, updated_at, birth_date].compact.present?
          patients = find_patient_record_by_date(
            created_at: created_at,
            updated_at: updated_at,
            birth_date: birth_date
          )
        end

        patients = patients.where(code: code) if code.present?
        patients = patients.search_vector(query) if query.present?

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

        patients
      end

      def select_patient_record(code:)
        patient = Patient::Record.browse.find_by!(code: code)
        patient.to_s
      rescue ActiveRecord::RecordNotFound
        "Patient's #{Patient::Record.human_attribute_name(:code)} #{code} does not exists"
      end

      def update_patient_record(code:, name: nil, age: nil, address: nil, email: nil, phone: nil, birth_date: nil)
        patient = Patient::Record.browse.find_by!(code: code)

        {
          name: name,
          age: age,
          full_address: address,
          email: email,
          msisdn: phone,
          birth_date: birth_date
        }.each do |attr, value|
          next if value.blank?

          patient.send(:"#{attr}=", value)
        end

        if patient.valid? && patient.save
          "Patient updated #{patient.to_string_ai}"
        else
          "Update failed #{patient.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotFound
        "Patient's #{Patient::Record.human_attribute_name(:code)} #{code} does not exists"
      end

      def patients_output(patients, query)
        return "No matching patient's record found" if patients.blank?

        output = patients.filter_map do |patient|
          next if patient.respond_to?(:neighbor_distance) && patient.neighbor_distance > NEIGHBOR_DISTANCE_TOLERENACE

          patient.to_string_ai
        end.join("\n\n")

        return "Improve #{query} to refine better matching results" if patients.any? && output.blank?

        return "No matching patient's record found" if output.blank?

        [
          "Patients found for #{query}:",
          output
        ].join("\n")
      end
    end
  end
end
