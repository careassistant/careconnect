# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class UpdateCustomerAgent < Assistant::BaseAgent
        ALLOWED_ATTRIBUTES = {
          "name" => :name,
          "email" => :email,
          "phone" => :msisdn,
          "contact_number" => :msisdn,
          "msisdn" => :msisdn
        }.freeze

        def advance(user_message)
          case @state
          when :resolving then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "UpdateCustomerAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected   = FieldExtractor.extract_customer_update_fields(user_message)
          @customer    = resolve_customer
          @attr_column = resolve_attribute
          require_value!

          @state = :confirming
          {reply: confirmation_summary, agent_state: serialize}
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action: :update_customer,
              params: build_action_params,
              done: true,
              summary: "Updated #{@customer[:code]}: #{@attr_column}."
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
          name = @collected[:customer_name].to_s.strip

          if code.present?
            rec = Customer::Record.find_by(code: code)
            raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless rec

            return serialize_customer(rec)
          end

          if name.empty?
            raise NeedsClarification.new(
              reply: "Which customer? Give a code or a name.",
              agent_state: serialize
            )
          end

          results = Customer::Record.search(name).to_a
          case results.size
          when 0
            raise NeedsClarification.new(reply: "No customer found matching '#{name}'.", agent_state: serialize)
          when 1
            serialize_customer(results.first)
          else
            raise NeedsClarification.new(
              reply: customer_choice_prompt(results),
              agent_state: serialize
            )
          end
        end

        def resolve_attribute
          raw    = @collected[:attribute].to_s.strip.downcase
          mapped = ALLOWED_ATTRIBUTES[raw]
          return mapped if mapped

          raise NeedsClarification.new(
            reply: "I can only update name, email, or phone — '#{raw}' isn't allowed.",
            agent_state: serialize
          )
        end

        def require_value!
          return if @collected[:value].to_s.strip.present?

          raise NeedsClarification.new(
            reply: "What should the new value be?",
            agent_state: serialize
          )
        end

        def build_action_params
          {code: @customer[:code], @attr_column => @collected[:value]}
        end

        def confirmation_summary
          <<~MSG.strip
            Please confirm update for #{@customer[:full_name]} (#{@customer[:code]}):
              #{@attr_column} → #{@collected[:value]}

            Reply yes to apply.
          MSG
        end

        def customer_choice_prompt(records)
          lines = records.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }
          "Which one?\n#{lines.join("\n")}"
        end

        def serialize_customer(record)
          {id: record.id, code: record.code, full_name: record.full_name}
        end

        def resolve_entities!
          @customer    = resolve_customer
          @attr_column = resolve_attribute
          require_value!
        end

        def restore(state)
          @customer    = state[:customer]
          @attr_column = state[:attr_column]&.to_sym
        end

        def extra_serialize
          {customer: @customer, attr_column: @attr_column}
        end
      end
    end
  end
end
