# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class QueueCustomerAgent < Assistant::BaseAgent
        def advance(user_message)
          case @state
          when :resolving then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "QueueCustomerAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected = FieldExtractor.extract_queue_fields(user_message)
          @customer  = resolve_customer
          @provider  = resolve_provider

          @state = :confirming
          {reply: confirmation_summary, agent_state: serialize}
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action: :enqueue_customer,
              params: {
                customer: Customer::Record.find(@customer[:id]),
                provider: Provider::Profile.find(@provider[:id])
              },
              done: true,
              summary: "#{@customer[:full_name]} queued with #{@provider[:full_name]}."
            }
          elsif negative?(user_message)
            @state = :resolving
            {reply: "Okay, what should I change?", agent_state: serialize}
          else
            {reply: "I didn't catch that — reply yes or no.", agent_state: serialize}
          end
        end

        def resolve_customer
          code = @collected[:customer_code].to_s.strip
          return resolve_customer_by_code(code) if code.present?

          name = @collected[:customer_name].to_s.strip
          if name.empty?
            raise NeedsClarification.new(
              reply: "Which customer? Give a code or a name.",
              agent_state: serialize
            )
          end

          resolve_customer_by_name(name)
        end

        def resolve_customer_by_code(code)
          rec = Customer::Record.find_by(code: code)
          unless rec
            raise NeedsClarification.new(
              reply: "No customer with code #{code}.",
              agent_state: serialize
            )
          end

          serialize_customer(rec)
        end

        def resolve_customer_by_name(name)
          results = Customer::Record.search(name).to_a
          case results.size
          when 0
            raise NeedsClarification.new(
              reply: "No customer matching '#{name}'.",
              agent_state: serialize
            )
          when 1
            serialize_customer(results.first)
          else
            raise NeedsClarification.new(
              reply: "Which customer? (multiple found)\n" +
                             results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }.join("\n"),
              agent_state: serialize
            )
          end
        end

        def resolve_provider
          name = @collected[:provider_name].to_s.strip
          if name.empty?
            raise NeedsClarification.new(
              reply: "Which provider/staff should they be queued with?",
              agent_state: serialize
            )
          end

          results = Provider::Profile.search(name).to_a
          case results.size
          when 0
            raise NeedsClarification.new(
              reply: "No provider matching '#{name}'.",
              agent_state: serialize
            )
          when 1
            {id: results.first.id, full_name: results.first.full_name}
          else
            raise NeedsClarification.new(
              reply: "Which provider/staff?\n" +
                             results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name}" }.join("\n"),
              agent_state: serialize
            )
          end
        end

        def resolve_entities!
          @customer = resolve_customer
          @provider = resolve_provider
        end

        def confirmation_summary
          <<~MSG.strip
            Please confirm:
              Queue #{@customer[:full_name]} (#{@customer[:code]})
              with #{@provider[:full_name]}

            Reply yes to add to the waiting list.
          MSG
        end

        def serialize_customer(record)
          {id: record.id, code: record.code, full_name: record.full_name}
        end

        def restore(state)
          @customer = state[:customer]
          @provider = state[:provider]
        end

        def extra_serialize
          {customer: @customer, provider: @provider}
        end
      end
    end
  end
end
