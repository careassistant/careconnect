# frozen_string_literal: true
module AI
  module Tools
    class ScheduleTool
      extend Langchain::ToolDefinition

      define_function :opening_hours, description: "Shows the opening hours" do
        property :user_id, type: "string", description: "user id", required: true
      end

      define_function :blocked_schedule, description: "Shows the blocked scheduled dates" do
        property :future_date, type: "string", description: "date time in ISO8601 format", required: true
      end

      define_function :book_schedule, description: "Book the available date" do
        property :future_date, type: "string", description: "string date time in ISO8601 format", required: true
      end

      def lookup_schedule(user_id:)
        user = User.find(user_id)
        [
          'Opening hours schedule',
          user.schedules.open.map(&:to_s)
        ].flatten.join("\n")
      end

      def blocked_schedule(future_date:)
        lookup_date = Time.zone.parse(future_date)
        "Congratulations the date #{lookup_date} is available for booking"
      end
    end
  end
end
