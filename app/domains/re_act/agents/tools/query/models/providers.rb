# frozen_string_literal: true

module ReAct
  module Tools
    class Query
      module Models
        class Providers < Base
          key "providers"
          backing Provider::Profile
          # Scoped associations on Provider::Profile — batch the projection's
          # availability/next_free_at reads instead of two queries per row.
          preload %i[in_session_events todays_absences]

          # The projection's richer availability: off_today (an absence
          # marker for today) outranks busy — a provider marked off may
          # still have a stale in_session event. Reads only the preloaded
          # associations.
          def self.provider_availability(provider)
            return "off_today" if provider.todays_absences.any?

            provider.in_session_events.any? ? "busy" : "available"
          end

          column(:code, &:code)
          column(:full_name, &:full_name)
          column(:status, &:status)
          column(:availability) { |p| provider_availability(p) }
          # next_free_at mirrors the retired find_provider payload: the end
          # of the provider's current in_session event, nil when free now.
          column(:next_free_at) { |p| p.in_session_events.map(&:ends_at).min&.iso8601 }

          filter "status", column: :status, kind: :enum
          filter "provider",
            kind: :id,
            columns: %i[id],
            resolve_id: ->(ref) { Resolvers.provider_ids(ref) },
            conditions: ->(ids) { {id: ids} },
            not_found: "no provider found matching '%s'"
          # Richer than Provider::Profile#availability (busy/available):
          # also folds in today's absence markers (mark_provider_unavailable
          # writes a Calendar::Schedule absence), so a provider marked off
          # never reads as free. :virtual — computed from events/schedules,
          # not a column; the scope lambda rewrites the relation for the
          # validated value.
          filter "availability",
            kind: :virtual,
            values: %w[available busy off_today],
            hint: "busy = currently in session; off_today = marked absent/sick/on leave today",
            scope: lambda { |rel, value|
              in_session = Calendar::Event.status_in_session
                .where(owner_type: "Provider::Profile").select(:owner_id)
              off_today  = Calendar::Schedule
                .where(owner_type: "Provider::Profile")
                .where(title: Calendar::Schedule::ABSENCE_TITLES.values, starts_at: Date.current.all_day)
                .select(:owner_id)
              case value
              when "busy" then rel.where(id: in_session)
              when "off_today" then rel.where(id: off_today)
              else rel.where.not(id: in_session).where.not(id: off_today)
              end
            }
        end
      end
    end
  end
end
