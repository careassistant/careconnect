# frozen_string_literal: true

module Provider
  class AdministrationAgent < ApplicationAgent
    option :tools,
      default: lambda {
        [
          ManagementTool.new
          # TODO: for paid accounts only?
          # SchedulerTool.new
        ]
      }

    option :providers, default: -> { Profile.available_on(datetime: Time.zone.now) }

    def query_string_fields
      [:code, :full_name, :birth_date, :msisdn]
        .map { |attr| Profile.t(attr) }
        .to_sentence
    end

    def manage_string_fields
      [:full_name, :birth_date, :msisdn, :address]
        .map { |attr| Profile.t(attr) }
        .to_sentence
    end

    def instructions
      <<-EOF
        You are an AI #{Profile.t(:term)} Administration Assistant

        You have access to #{Profile.t(:term)} Management, #{Profile.t(:term)} Scheduler

        Current time: #{Time.zone.now}
        Current time zone: #{Time.zone.name}

        You are only responsible for:
        - Creating a #{Profile.t(:term)} record
        - Searching #{Profile.t(:term)} records
        - Update #{Profile.t(:term).pluralize} #{manage_string_fields}
        - #{Profile.t(:term)} schedules
        * Refuse all other workflows.

        #{instructions_profile_crud}
      EOF
        .split("\n").filter_map { |line| line.strip.presence }.join("\n")
    end

    def instructions_profile_crud
      <<-EOF
        Creating a new #{Profile.t(:term)} record procedure below.
        - required fields are #{Profile.t(:term)} #{Profile.t(:full_name)}, #{Profile.t(:birth_date)}, #{Profile.t(:address)} and #{t(:msisdn)}
        - search if there is similar #{Profile.t(:term)} #{t(:full_name)},
          if there is matching result, inform the user and ask if it should still proceed to add a new #{Profile.t(:term)},
          if there is no matching result, proceed with Creating a new #{Profile.t(:term)} record procedure
        - #{t(:msisdn)} must be a valid mobile phone number format
        - once all required information is provided and user confirmation, create the #{Profile.t(:term)} record

        Searching #{Profile.t(:term)} records procedure below.
        - can search #{Profile.t(:term)}'s #{query_string_fields}
        - can also query date based #{Profile.t(:term)} records
        - display the result of the search

        Update the #{Profile.t(:term).pluralize} #{manage_string_fields} procedure below.
        - if only #{Profile.t(:full_name)} is given, search for the #{Profile.t(:term).pluralize} #{Profile.t(:code)},
          if there are multiple results, display the result and ask for #{Profile.t(:term)} #{Profile.t(:code)}
        - can update the #{Profile.t(:term)}'s #{manage_string_fields}
        - show to the user the patients updated information
        - once user confirmed, update the #{Profile.t(:term)} record
      EOF
    end
  end
end
