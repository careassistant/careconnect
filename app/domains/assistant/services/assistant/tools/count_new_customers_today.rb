# frozen_string_literal: true

module Assistant
  module Tools
    class CountNewCustomersToday < RubyLLM::Tool
      description "Count customers created today vs 7-day rolling average. " \
                  "Helps spot trends."

      def self.read?  = true
      def self.write? = false

      def execute
        today_range = Time.zone.now.beginning_of_day..Time.zone.now
        past_range  = 7.days.ago.beginning_of_day..1.day.ago.end_of_day

        today_count   = Customer::Record.where(created_at: today_range).count
        past_total    = Customer::Record.where(created_at: past_range).count
        seven_day_avg = (past_total.to_f / 7).round(1)

        delta_pct = if seven_day_avg.zero?
                      0.0
                    else
                      (((today_count - seven_day_avg) / seven_day_avg) * 100).round(1)
                    end

        {
          today: today_count,
          seven_day_avg: seven_day_avg,
          delta_pct: delta_pct,
          recorded_at: Time.current.iso8601
        }
      end
    end
  end
end
