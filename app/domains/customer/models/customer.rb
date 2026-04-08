# frozen_string_literal: true

module Customer
  CODE_CHARSET                 = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  RESULT_LIMIT                 = 20
  NEIGHBOR_DISTANCE_TOLERENACE = 0.20

  module_function

  include Translation

  def table_name_prefix
    "customer_"
  end

  def booked_today
    Record.includes(:booked_events)
      .joins(:booked_events)
      .merge(Calendar::Event.where(created_at: Date.today.all_day))
  end

  def active_booking
    Record.joins(:booked_events).merge(Calendar::Event.not_done)
  end
end
