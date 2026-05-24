# frozen_string_literal: true

module Calendar
  CODE_CHARSET = "BCdfGHjKlMNPRStVWXYZ1234567890"

  WDAY = {
    sun: 0,
    mon: 1,
    tue: 2,
    wed: 3,
    thu: 4,
    fri: 5,
    sat: 6
  }.freeze

  module_function

  include Translation

  def table_name_prefix
    "calendar_"
  end

  def waiting_list(customer: nil)
    Organization.current.events.browse.list(customer: customer).status_upcoming.to_a.concat(
      available_profiles.filter_map do |profile|
        profile.events.list(customer: customer).status_upcoming
      end.flatten
    ).compact
  end

  def in_session_list(customer: nil)
    Organization.current.events.browse.list(customer: customer)
      .status_in_session.to_a.concat(
        available_profiles.filter_map do |profile|
          profile.events.list(customer: customer).status_in_session
        end.flatten
      ).compact
  end

  def available_profiles
    Provider::Profile.available_on(datetime: Time.zone.now.all_day).includes(:events)
  end
end
