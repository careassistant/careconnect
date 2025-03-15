# frozen_string_literal: true

module AI
  module Tools
    class PatientJournalManagementTool < BaseTool
      extend Langchain::ToolDefinition

      option :practitioner

      define_function :create_journal_entry, description: "Creates a new journal entry for a patient" do
        property :patient_code,
          type: "string",
          description: "Patient's unique code",
          required: true
        property :entry,
          type: "string",
          description: "Content of the journal entry",
          required: true
      end

      define_function :search_journal_entries, description: "Search journal entries for a patient" do
        property :patient_code,
          type: "string",
          description: "Patient's unique code",
          required: true
        property :query,
          type: "string",
          description: "Query string to search within journal entries",
          required: false
        property :date,
          type: "string",
          description: "Date to filter journal entries in ISO8601 format",
          required: false
      end

      def create_journal_entry(patient_code:, entry:, date:)
        patient       = Patient::Record.browse.find_by!(code: patient_code)
        journal_entry = patient.journal_entries.new(content: entry, date: Date.parse(date))

        if journal_entry.valid? && journal_entry.save
          "Journal entry created for patient #{patient_code}"
        else
          "Invalid entry: #{journal_entry.errors.full_messages.to_sentence}"
        end
      rescue ActiveRecord::RecordNotFound
        "Patient with code #{patient_code} does not exist"
      end

      def search_journal_entries(patient_code:, query: nil, date: nil)
        patient = Patient::Record.browse.find_by!(code: patient_code)
        entries = patient.journal_entries

        entries = entries.where("content LIKE ?", "%#{query}%") if query.present?
        entries = entries.where(date: Date.parse(date)) if date.present?

        return "No journal entries found" if entries.blank?

        entries.map(&:to_s).join("\n\n")
      rescue ActiveRecord::RecordNotFound
        "Patient with code #{patient_code} does not exist"
      end
    end
  end
end
