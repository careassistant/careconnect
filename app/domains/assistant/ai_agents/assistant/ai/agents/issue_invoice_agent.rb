# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class IssueInvoiceAgent < Assistant::BaseAgent
        def advance(user_message)
          case @state
          when :resolving  then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "IssueInvoiceAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected = FieldExtractor.extract_invoice_fields(user_message)
          @order     = resolve_order

          @state = :confirming
          { reply: confirmation_summary, agent_state: serialize }
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action:  :issue_invoice,
              params:  { order: Commerce::Order.find(@order[:id]) },
              done:    true,
              summary: "Invoice issued for order ##{@order[:id]}."
            }
          elsif negative?(user_message)
            @state = :resolving
            { reply: "Okay, what should I change?", agent_state: serialize }
          else
            { reply: "I didn't catch that — reply yes or no.", agent_state: serialize }
          end
        end

        def resolve_order
          customer = resolve_customer_for_invoice
          order    = Commerce::Order
                       .where(customer: customer, status: :checking_out)
                       .order(created_at: :desc)
                       .first

          unless order
            raise NeedsClarification.new(
              reply:       "No order ready for invoice for #{customer.full_name} — sessions must be finished first.",
              agent_state: serialize
            )
          end

          { id: order.id }
        end

        def resolve_customer_for_invoice
          code = @collected[:customer_code].to_s.strip
          return resolve_customer_by_code(code) if code.present?

          name = @collected[:customer_name].to_s.strip
          raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize) if name.empty?

          resolve_customer_by_name(name)
        end

        def resolve_customer_by_code(code)
          customer = Customer::Record.find_by(code: code)
          raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless customer

          customer
        end

        def resolve_customer_by_name(name)
          results = Customer::Record.search(name).to_a
          case results.size
          when 0 then raise NeedsClarification.new(reply: "No customer matching '#{name}'.", agent_state: serialize)
          when 1 then results.first
          else
            raise NeedsClarification.new(
              reply: "Which customer?\n" + results.each_with_index.map { |r, i|
                "  #{i + 1}. #{r.full_name} (#{r.code})"
              }.join("\n"),
              agent_state: serialize
            )
          end
        end

        def confirmation_summary
          order = Commerce::Order.find(@order[:id])
          <<~MSG.strip
            Please confirm:
              Issue invoice for #{order.customer.full_name} (#{order.customer.code})
              Order ##{order.id} (#{order.line_items.count} items)

            Reply yes to finalize.
          MSG
        end

        def resolve_entities!
          @order = resolve_order
        end

        def restore(state)
          @order = state[:order]
        end

        def extra_serialize
          { order: @order }
        end
      end
    end
  end
end
