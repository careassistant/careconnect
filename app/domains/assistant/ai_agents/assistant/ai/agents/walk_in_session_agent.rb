# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class WalkInSessionAgent < Assistant::BaseAgent
        def advance(user_message)
          case @state
          when :resolving  then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "WalkInSessionAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected = FieldExtractor.extract_session_fields(user_message)

          @customer = resolve_customer(@collected[:customer_name], @collected[:customer_code])
          @provider = resolve_provider(@collected[:provider_name])
          @services = resolve_services(Array(@collected[:service_names]))

          @state = :confirming
          { reply: confirmation_summary, agent_state: serialize }
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action:  :start_walk_in_session,
              params:  build_action_params,
              done:    true,
              summary: success_summary
            }
          elsif negative?(user_message)
            @state = :resolving
            { reply: "Okay, what should I change?", agent_state: serialize }
          else
            { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
          end
        end

        def build_action_params
          {
            customer: customer_or_new,
            provider: Provider::Profile.find(@provider[:id]),
            services: @services.map { |s| Catalog::Service.find(s[:id]) }
          }
        end

        def customer_or_new
          return Customer::Record.find(@customer[:id]) if @customer[:id]

          Customer::Record.create!(name: @customer[:full_name])
        end

        def resolve_customer(name, code)
          return resolve_by_code(Customer::Record, code) if code.present?

          results = Customer::Record.search(name.to_s).to_a
          case results.size
          when 0
            { id: nil, code: nil, full_name: name, new: true }
          when 1
            serialize_customer(results.first, new: false)
          else
            raise NeedsClarification.new(
              reply:       customer_choice_prompt(results),
              agent_state: serialize
            )
          end
        end

        def resolve_provider(name)
          results = Provider::Profile.search(name.to_s).to_a
          if results.empty?
            raise NeedsClarification.new(reply: "I don't know that provider.", agent_state: serialize)
          end

          if results.size > 1
            raise NeedsClarification.new(
              reply:       provider_choice_prompt(results),
              agent_state: serialize
            )
          end

          { id: results.first.id, full_name: results.first.full_name }
        end

        def resolve_services(names)
          if names.empty?
            raise NeedsClarification.new(reply: "Which service?", agent_state: serialize)
          end

          names.map do |name|
            hits = Catalog::Service.search(name).to_a
            if hits.empty?
              raise NeedsClarification.new(
                reply:       "I don't know that service: #{name}",
                agent_state: serialize
              )
            end
            if hits.size > 1
              raise NeedsClarification.new(
                reply:       "Multiple services match #{name} — which one?",
                agent_state: serialize
              )
            end

            { id: hits.first.id, name: hits.first.name, price: hits.first.price.to_s }
          end
        end

        def resolve_by_code(klass, code)
          rec = klass.find_by(code: code)
          unless rec
            raise NeedsClarification.new(
              reply:       "No #{klass.name} with code #{code}.",
              agent_state: serialize
            )
          end

          serialize_customer(rec, new: false)
        end

        def serialize_customer(record, new:)
          { id: record.id, code: record.code, full_name: record.full_name, new: new }
        end

        def confirmation_summary
          services_line = @services.map { |s| s[:name] }.join(", ")
          tag      = @customer[:new] ? " (new)" : ""
          code_tag = @customer[:code].present? ? " (#{@customer[:code]})" : ""
          <<~MSG.strip
            Please confirm:
              Customer:  #{@customer[:full_name]}#{tag}#{code_tag}
              Service:   #{services_line}
              Provider:  #{@provider[:full_name]}

            Reply yes to start the session.
          MSG
        end

        def customer_choice_prompt(records)
          options = records.each_with_index.map { |r, i| "#{i + 1}. #{r.full_name} (#{r.code})" }
          "I found multiple customers — which one?\n#{options.join("\n")}"
        end

        def provider_choice_prompt(records)
          options = records.each_with_index.map { |r, i| "#{i + 1}. #{r.full_name}" }
          "Multiple providers match — which one?\n#{options.join("\n")}"
        end

        def success_summary
          names = @services.map { |s| s[:name] }.join(", ")
          "Session started — #{names} for #{@customer[:full_name]}."
        end

        def resolve_entities!
          @customer = resolve_customer(@collected[:customer_name], @collected[:customer_code])
          @provider = resolve_provider(@collected[:provider_name])
          @services = resolve_services(Array(@collected[:service_names]))
        end

        def restore(state)
          @customer = state[:customer]&.transform_keys(&:to_sym)
          @provider = state[:provider]&.transform_keys(&:to_sym)
          @services = (state[:services] || []).map { |s| s.transform_keys(&:to_sym) }
        end

        def extra_serialize
          { customer: @customer, provider: @provider, services: @services }
        end
      end
    end
  end
end
