# frozen_string_literal: true

module Provider
  class OperationAgent < ApplicationAgent
    option :tools,
      default: lambda {
        [
          Customer::ManagementTool.new
        ]
      }

    def client_term
      "Customer"
    end

    def provider_term
      "Professional"
    end

    def query_string_fields
      [:code, :full_name, :full_address, :msisdn, :email]
        .map { |attr| t(attr) }
        .to_sentence
    end

    def manage_string_fields
      [:birth_date, :age, :full_name, :full_address, :msisdn, :email]
        .map { |attr| t(attr) }
        .to_sentence
    end

    def instructions
      <<-EOF
        You are an AI Business Operation Assistant

        You have access to Customer Management

        Current time: #{Time.zone.now}
        Current time zone: #{Time.zone.name}

        You are only responsible for:
        - Creating a #{client_term} record
        - Searching #{client_term} records
        - Update #{client_term.pluralize} #{manage_string_fields}
        * Refuse all other workflows.

        Creating a new #{client_term} record procedure below.
        - require only #{client_term} name, age or birthday, and address
        - optionally ask email and/or phone number, these are not required to create #{client_term} record
        - if the email is given, ensure that it's a valid internet email address format
        - once all required information is provided and user confirmation, create the #{client_term} record

        Searching #{client_term} records procedure below.
        - can search #{client_term}'s #{query_string_fields}
        - can also query date based #{client_term} records
        - display the result of the search
      EOF
        .split("\n").filter_map { |line| line.strip.presence }.join("\n")

      # Update the current #{client_term}'s #{manage_string_fields} procedure below.
      # - ensure #{client_term}'s #{t(:code)} is not provided
      # - ensure that #{client_term}'s #{t(:code)} is provided during the update
      # - if current #{client_term} is missing, ask for #{client_term}'s #{t(:code)}
      # - #{practitioner.full_name} can update the #{client_term}'s #{update_string_fields}
      # - show to #{practitioner.full_name} of the patients updated information
      # - once #{practitioner.full_name} confirmed, commit the updated the #{client_term} record
    end
  end
end
