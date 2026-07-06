# frozen_string_literal: true

module ReAct
  module Tools
    class ListAvailableProviders < Domain::Ports::Tool
      include Dry::Monads[:result]

      def name = "list_available_providers"

      def description
        "List providers who are currently available (not in a session). Returns up to 5. " \
          "Use when no provider is named in a booking request."
      end

      def schema = {}

      # rubocop:disable Lint/UnusedMethodArgument -- context: is the port's keyword interface
      def call(context:)
        available = Provider::Profile.available_on(datetime: Time.zone.now.all_day)
        busy_ids  = Calendar::Event.status_in_session.where(owner_type: "Provider::Profile").pluck(:owner_id)
        records   = available.where.not(id: busy_ids).order(:id).limit(5)
        return Failure[:tool_error, "no providers currently available"] if records.empty?

        Success({providers: records.map { |p| {id: p.id, code: p.code, full_name: p.full_name} }})
      end
      # rubocop:enable Lint/UnusedMethodArgument
    end
  end
end
