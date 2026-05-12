# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class FinishSessionAgent < Assistant::BaseAgent
        def advance(user_message)
          @collected = FieldExtractor.extract_finish_fields(user_message)
          event      = resolve_event

          @state = :done
          {
            action:  :finish_session,
            params:  { event: event },
            done:    true,
            summary: "Session finished for #{event.customer.full_name}."
          }
        end

        def advance_with_params(params)
          @collected = params.to_h.symbolize_keys
          event      = resolve_event

          @state = :done
          {
            action:  :finish_session,
            params:  { event: event },
            done:    true,
            summary: "Session finished for #{event.customer.full_name}."
          }
        end

        private

        def resolve_event
          return resolve_event_by_session_code if @collected[:session_code].present?
          return resolve_event_by_customer_code if @collected[:customer_code].present?
          return resolve_event_by_customer_name if @collected[:customer_name].present?

          raise NeedsClarification.new(
            reply:       "Which session? Give a customer code, name, or session code.",
            agent_state: serialize
          )
        end

        def resolve_event_by_session_code
          event = Calendar::Event.find_by_hashid(@collected[:session_code])
          unless event && event.status_in_session?
            raise NeedsClarification.new(
              reply:       "No active session matching #{@collected[:session_code]}.",
              agent_state: serialize
            )
          end
          event
        end

        def resolve_event_by_customer_code
          customer = Customer::Record.find_by(code: @collected[:customer_code])
          unless customer
            raise NeedsClarification.new(
              reply:       "No customer with code #{@collected[:customer_code]}.",
              agent_state: serialize
            )
          end
          in_session_for(customer)
        end

        def resolve_event_by_customer_name
          results = Customer::Record.search(@collected[:customer_name]).to_a
          case results.size
          when 0
            raise NeedsClarification.new(
              reply:       "No customer matching '#{@collected[:customer_name]}'.",
              agent_state: serialize
            )
          when 1
            in_session_for(results.first)
          else
            raise_ambiguous_customer(results)
          end
        end

        def in_session_for(customer)
          event = Calendar::Event
                    .where(customer: customer, status: :in_session)
                    .order(starts_at: :desc)
                    .first
          unless event
            raise NeedsClarification.new(
              reply:       "No active session for #{customer.full_name} — they may not be in session.",
              agent_state: serialize
            )
          end
          event
        end

        def raise_ambiguous_customer(records)
          lines = records.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }
          raise NeedsClarification.new(
            reply:       "Which one? (multiple customers matched)\n#{lines.join("\n")}",
            agent_state: serialize
          )
        end
      end
    end
  end
end
