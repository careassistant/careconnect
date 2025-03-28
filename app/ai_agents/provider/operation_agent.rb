# frozen_string_literal: true

module Provider
  class OperationAgent < ApplicationAgent
    option :tools,
      default: lambda {
        [
          Customer::ManagementTool.new

        ]
      }

    option :providers, default: -> { Profile.available_on(datetime: Time.zone.now) }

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

        You have access to #{client_term} Management, #{client_term} Queue Management

        Current time: #{Time.zone.now}
        Current time zone: #{Time.zone.name}

        You are only responsible for:
        - Creating a #{client_term} record
        - Searching #{client_term} records
        - Update #{client_term.pluralize} #{manage_string_fields}
        * Refuse all other workflows.

        #{instructions_customer_crud}
      EOF
        .split("\n").filter_map { |line| line.strip.presence }.join("\n")
    end

    def instructions_customer_crud
      <<-EOF
        Creating a new #{client_term} record procedure below.
        - required fields are #{client_term} #{t(:full_name)}, #{t(:age)} or #{t(:birth_date)}, and #{t :full_address}, optional fields are #{t(:email)} and #{t(:msisdn)}
        - if #{t(:email)} is given, ensure that it's a valid internet email address format
        - if #{t(:msisdn)} is given, ensure that it's a valid mobile phone number format
        - inform the user the optional fields that can be provided
        - once all required information is provided and user confirmation, create the #{client_term} record
        - upon confirmation to be save, search for similar customer #{query_string_fields}, then check for duplicates, inform the user of existing duplicate customer record

        Searching #{client_term} records procedure below.
        - can search #{client_term}'s #{query_string_fields}
        - can also query date based #{client_term} records
        - display the result of the search

        Update the #{client_term.pluralize} #{manage_string_fields} procedure below.
        - if only #{t(:full_name)} is given, search for the #{client_term.pluralize} #{t(:code)},
          - if there are multiple results, display the result and ask for #{client_term} #{t(:code)}
        - can update the #{client_term}'s #{manage_string_fields}
        - show to the user the patients updated information
        - once user confirmed, update the #{client_term} record
      EOF
    end
  end
end
