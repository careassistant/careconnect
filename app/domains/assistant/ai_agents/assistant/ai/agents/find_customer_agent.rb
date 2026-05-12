# frozen_string_literal: true

module Assistant
  module AI
    module Agents
      class FindCustomerAgent < Assistant::BaseAgent
        def advance(user_message)
          @collected = FieldExtractor.extract_customer_query(user_message)
          query      = build_query
          raise_missing_query! if query.blank?

          results = Customer::Record.search(query).to_a
          @state  = :done

          {reply: format_results(results), done: true, summary: "Lookup complete."}
        end

        def advance_with_params(params)
          @collected = params.to_h.symbolize_keys
          query      = build_query
          raise_missing_query! if query.blank?

          results = Customer::Record.search(query).to_a
          @state  = :done
          {reply: format_results(results), done: true, summary: "Lookup complete."}
        end

        private

        def build_query
          @collected[:customer_code].presence ||
            @collected[:customer_name].presence ||
            @collected[:contact_number].presence
        end

        def raise_missing_query!
          raise NeedsClarification.new(
            reply: "What should I search by — code, name, or phone?",
            agent_state: serialize
          )
        end

        def format_results(results)
          case results.size
          when 0
            "No customer found."
          when 1
            format_one(results.first)
          else
            header = "Found #{results.size} customers:"
            lines  = results.each_with_index.map { |r, i| "  #{i + 1}. #{r.full_name} (#{r.code})" }
            ([header] + lines).join("\n")
          end
        end

        def format_one(record)
          <<~MSG.strip
            Customer:  #{record.full_name}
            Code:      #{record.code}
          MSG
        end
      end
    end
  end
end
