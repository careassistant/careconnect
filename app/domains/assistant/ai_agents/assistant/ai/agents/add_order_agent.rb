# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class AddOrderAgent < Assistant::BaseAgent
        def advance(user_message)
          case @state
          when :resolving then resolve_and_confirm(user_message)
          when :confirming then handle_confirmation(user_message)
          else
            raise "AddOrderAgent in unexpected state: #{@state.inspect}"
          end
        end

        private

        def resolve_and_confirm(user_message)
          @collected = FieldExtractor.extract_add_order_fields(user_message)
          @order     = resolve_order
          @item      = resolve_item
          @quantity  = (@collected[:quantity] || 1).to_i

          @state = :confirming
          {reply: confirmation_summary, agent_state: serialize}
        end

        def handle_confirmation(user_message)
          if affirmative?(user_message)
            @state = :done
            {
              action: :add_order_item,
              params: {
                order: Commerce::Order.find(@order[:id]),
                catalog_item: Catalog::Service.find(@item[:id]),
                quantity: @quantity
              },
              done: true,
              summary: "Added #{@item[:name]} × #{@quantity}."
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
              reply: "No active order for #{customer.full_name} — they may not be in a session.",
              agent_state: serialize
            )
          end

          {id: order.id, status: order.status.to_s}
        end

        def resolve_customer_for_order
          code = @collected[:customer_code].to_s.strip
          name = @collected[:customer_name].to_s.strip

          return resolve_customer_by_code(code) if code.present?

          resolve_customer_by_name(name)
        end

        def resolve_customer_by_code(code)
          customer = Customer::Record.find_by(code: code)
          raise NeedsClarification.new(reply: "No customer with code #{code}.", agent_state: serialize) unless customer

          customer
        end

        def resolve_customer_by_name(name)
          if name.empty?
            raise NeedsClarification.new(reply: "Which customer? Give a code or a name.", agent_state: serialize)
          end

          results = Customer::Record.search(name).to_a
          case results.size
          when 0
            raise NeedsClarification.new(reply: "No customer matching '#{name}'.", agent_state: serialize)
          when 1
            results.first
          else
            raise NeedsClarification.new(
              reply: "Which customer?\n" + results.each_with_index.map { |r, i|
                "  #{i + 1}. #{r.full_name} (#{r.code})"
              }.join("\n"),
              agent_state: serialize
            )
          end
        end

        def resolve_item
          name = @collected[:item_name].to_s.strip
          raise NeedsClarification.new(reply: "Which service or product?", agent_state: serialize) if name.empty?

          results = Catalog::Service.search(name).to_a
          case results.size
          when 0
            raise NeedsClarification.new(reply: "I don't know that item: #{name}", agent_state: serialize)
          when 1
            item = results.first
            {id: item.id, name: item.name, price: item.price.to_s}
          else
            raise NeedsClarification.new(
              reply: "Multiple items match '#{name}' — which one?\n" + results.each_with_index.map { |r, i|
                "  #{i + 1}. #{r.name}"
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
              Add to #{customer_label}'s order ##{order.id}:
                #{@item[:name]} × #{@quantity} (₱#{@item[:price]})

            Reply yes to add.
          MSG
        end

        def resolve_entities!
          @order    = resolve_order
          @item     = resolve_item
          @quantity = (@collected[:quantity] || 1).to_i
        end

        def restore(state)
          @order    = state[:order]&.transform_keys(&:to_sym)
          @item     = state[:item]&.transform_keys(&:to_sym)
          @quantity = state[:quantity]
        end

        def extra_serialize
          {order: @order, item: @item, quantity: @quantity}
        end
      end
    end
  end
end
