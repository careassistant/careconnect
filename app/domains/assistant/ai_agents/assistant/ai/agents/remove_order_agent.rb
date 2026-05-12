# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class RemoveOrderAgent < Assistant::BaseAgent
        def advance(user_message)
          case @state
          when :resolving then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "RemoveOrderAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected = FieldExtractor.extract_remove_order_fields(user_message)
          @order     = resolve_order
          @item      = resolve_item_on_order

          @state = :confirming
          {reply: confirmation_summary, agent_state: serialize}
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action: :remove_order_item,
              params: {order_item: Commerce::OrderItem.find(@item[:id])},
              done: true,
              summary: "Removed #{@item[:name]}."
            }
          elsif negative?(user_message)
            @state = :resolving
            {reply: "Okay, what should I change?", agent_state: serialize}
          else
            {reply: "I didn't catch that — reply yes or no.", agent_state: serialize}
          end
        end

        def resolve_order
          customer = resolve_customer_for_order
          order    = Commerce::Order
            .where(customer: customer)
            .order(created_at: :desc)
            .detect(&:modifiable?)

          unless order
            raise NeedsClarification.new(
              reply: "No active order for #{customer.full_name}.",
              agent_state: serialize
            )
          end

          {id: order.id}
        end

        def resolve_customer_for_order
          code = @collected[:customer_code].to_s.strip
          return resolve_customer_by_code(code) if code.present?

          name = @collected[:customer_name].to_s.strip
          if name.empty?
            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize)
          end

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

        def resolve_item_on_order
          name = @collected[:item_name].to_s.strip
          raise NeedsClarification.new(reply: "Which item should I remove?", agent_state: serialize) if name.empty?

          order = Commerce::Order.find(@order[:id])
          hits  = order.line_items.where("description ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(name)}%").to_a

          case hits.size
          when 0
            raise NeedsClarification.new(
              reply: "#{name} is not on this order.",
              agent_state: serialize
            )
          when 1
            {id: hits.first.id, name: hits.first.description}
          else
            raise NeedsClarification.new(
              reply: "Multiple items match '#{name}' — which one?\n" + hits.each_with_index.map { |r, i|
                "  #{i + 1}. #{r.description}"
              }.join("\n"),
              agent_state: serialize
            )
          end
        end

        def confirmation_summary
          order          = Commerce::Order.find(@order[:id])
          customer_label = order.customer ? "#{order.customer.full_name} (#{order.customer.code})" : "this order"

          <<~MSG.strip
            Please confirm:
              Remove from #{customer_label}'s order ##{order.id}:
                #{@item[:name]}

            Reply yes to remove.
          MSG
        end

        def resolve_entities!
          @order = resolve_order
          @item  = resolve_item_on_order
        end

        def restore(state)
          @order = state[:order]
          @item  = state[:item]
        end

        def extra_serialize
          {order: @order, item: @item}
        end
      end
    end
  end
end
