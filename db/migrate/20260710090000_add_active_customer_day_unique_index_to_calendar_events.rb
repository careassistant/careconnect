# frozen_string_literal: true

# DB backstop for the customer-uniqueness validation: one active event
# (upcoming/in_session/tentative) per customer per list_date, so a concurrent
# double-queue can't race past the application check. Status-less rows (late
# markers) have no customer and are exempt via the predicate.
class AddActiveCustomerDayUniqueIndexToCalendarEvents < ActiveRecord::Migration[8.0]
  def change
    add_index :calendar_events,
      [:customer_type, :customer_id, :list_date],
      unique: true,
      where: "customer_id IS NOT NULL AND status IN (0, 3, 4)",
      name: "index_calendar_events_on_active_customer_day"
  end
end
