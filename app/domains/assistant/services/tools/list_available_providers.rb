# frozen_string_literal: true

module Assistant
  module Tools
    class ListAvailableProviders < Base
      description "List providers who are currently available (not in a session). " \
                  "Returns up to 5. Use when no provider is named in a walk-in request."

      def self.read? = true

      def self.write? = false

      def execute
        available = Provider::Profile.available_on(datetime: Time.zone.now.all_day)
        busy_ids  = Calendar::Event.status_in_session.where(owner_type: "Provider::Profile").pluck(:owner_id)
        records   = available.where.not(id: busy_ids).order(:id).limit(5)
        return {error: "no_providers_available"} if records.empty?

        {providers: records.map { |p| {id: p.id, code: p.code, full_name: p.full_name} }}
      end
    end
  end
end
