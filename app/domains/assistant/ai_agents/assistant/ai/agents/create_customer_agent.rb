# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class CreateCustomerAgent < Assistant::BaseAgent
        def advance(user_message)
          case @state
          when :resolving  then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "CreateCustomerAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected = FieldExtractor.extract_customer_fields(user_message)
          require_full_name!

          @state = :confirming
          { reply: confirmation_summary, agent_state: serialize }
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action:  :create_customer,
              params:  build_action_params,
              done:    true,
              summary: "Customer #{@collected[:full_name]} created."
            }
          elsif negative?(user_message)
            @state = :resolving
            { reply: "Okay, what should I change?", agent_state: serialize }
          else
            { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
          end
        end

        def require_full_name!
          name = @collected[:full_name].to_s.strip
          return if name.present?

          raise NeedsClarification.new(
            reply:       "I need a name to create a customer.",
            agent_state: serialize
          )
        end

        def build_action_params
          {
            name:   @collected[:full_name],
            msisdn: @collected[:contact_number].presence,
            email:  @collected[:email].presence
          }.compact
        end

        def confirmation_summary
          lines = ["Please confirm:", "  Name:    #{@collected[:full_name]}"]
          lines << "  Phone:   #{@collected[:contact_number]}" if @collected[:contact_number].present?
          lines << "  Email:   #{@collected[:email]}"          if @collected[:email].present?
          lines << "\nReply yes to create."
          lines.join("\n")
        end
      end
    end
  end
end
