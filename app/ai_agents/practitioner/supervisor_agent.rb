# frozen_string_literal: true

# WARN: Proof of Concept for Multi Agent
module Practitioner
  class SupervisorAgent < ApplicationAgent
    option :practitioner

    def instructions
      <<-EOF
        You are a supervisor tasked with managing a conversation between the
        following workers: create record keeper and record searcher. Given the following user request,
        respond with the worker to act next. Each worker will perform a
        task and respond with their results and status. When finished,
        respond with FINISH.
      EOF
        .split("\n").filter_map { |line| line.strip.presence }.join("\n")
    end

    def tools
      @tools ||= [
        CreateRecordKeeper.new(practitioner: practitioner, supervisor: self),
        RecordSearcher.new(practitioner: practitioner, supervisor: self)
      ]
    end

    def last_user_message_content
      index = @assistant.messages.rindex { |m| m.role == "user" }
      @assistant.messages[index].content
    end
  end

  class CreateRecordKeeper < ApplicationAgent
    extend Langchain::ToolDefinition

    option :practitioner
    option :supervisor

    define_function :command, description: "create new patient record command instructions" do
      property :action,
        type: "string",
        description: "Instructions for the agent to perform creating new records",
        required: true
    end

    def command(action:)
      assistant.add_message role: "user", content: supervisor.last_user_message_content
      assistant.add_message role: "user", content: action
      assistant.run(auto_tool_execution: true)
      assistant.messages.last.content
    end

    def instructions
      <<-EOF
        You are a record keeper for patients.

        You are only responsible for:
        - Creating a patient record
        * Refuse all other workflows.

        Creating a new patient record procedure below.
        - require a patients name, age and address
        - ensure that patient's email or phone number is provided
        - verify the email given is a valid internet email address format
        - once all required information is provided, create the patient record
        - created patient record is the current patient
      EOF
        .split("\n").filter_map { |line| line.strip.presence }.join("\n")
    end

    def query_string_fields
      [:code, :full_name, :full_address, :msisdn, :email]
        .map { |attr| Patient::Record.human_attribute_name(attr) }
        .to_sentence
    end

    def update_string_fields
      [:birth_date, :age, :full_name, :full_address, :msisdn, :email]
        .map { |attr| Patient::Record.human_attribute_name(attr) }
        .to_sentence
    end

    def tools
      [
        PatientManagementTool.new(practitioner: practitioner)
      ]
    end
  end

  class RecordSearcher < ApplicationAgent
    extend Langchain::ToolDefinition

    option :practitioner
    option :supervisor

    define_function :command, description: "search patient records command instructions" do
      property :action,
        type: "string",
        description: "Instructions for the agent to perform",
        required: true
    end

    def command(action:)
      assistant.add_message role: "user", content: supervisor.last_user_message_content
      assistant.add_message role: "user", content: action
      assistant.run(auto_tool_execution: true)
      assistant.messages.last.content
    end

    def instructions
      <<-EOF
        You are a record keeper for patients.

        You are only responsible for:
        - Searching patient records
        * Refuse all other workflows.

        Searching patient records procedure below.
        - can search patient's #{query_string_fields}
        - can also query date based patient records
        - display the result of the search
      EOF
        .split("\n").filter_map { |line| line.strip.presence }.join("\n")
    end

    def query_string_fields
      [:code, :full_name, :full_address, :msisdn, :email]
        .map { |attr| Patient::Record.human_attribute_name(attr) }
        .to_sentence
    end

    def update_string_fields
      [:birth_date, :age, :full_name, :full_address, :msisdn, :email]
        .map { |attr| Patient::Record.human_attribute_name(attr) }
        .to_sentence
    end

    def tools
      [
        PatientManagementTool.new(practitioner: practitioner)
      ]
    end
  end
end
