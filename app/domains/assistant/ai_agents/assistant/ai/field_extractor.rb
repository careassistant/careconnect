# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      module_function

      def extract_session_fields(user_message)
        data = llm_chat(schema: SessionSchema, ask: user_message)

        # Flatten service_names: schema returns array of objects [{service: "haircut"}]
        if data[:service_names].is_a?(Array)
          data[:service_names] = data[:service_names].filter_map do |item|
            item.is_a?(Hash) ? (item["service"] || item[:service]) : item
          end
        end

        data
      end

      def extract_customer_query(user_message)
        llm_chat(schema: CustomerQuerySchema, ask: user_message)
      end

      def extract_customer_update_fields(user_message)
        llm_chat(schema: CustomerUpdateSchema, ask: user_message)
      end

      def extract_add_order_fields(user_message)
        llm_chat(schema: AddOrderSchema, ask: user_message)
      end

      def extract_remove_order_fields(user_message)
        llm_chat(schema: RemoveOrderSchema, ask: user_message)
      end

      def extract_invoice_fields(user_message)
        llm_chat(schema: IssueInvoiceSchema, ask: user_message)
      end

      def extract_queue_fields(user_message)
        llm_chat(schema: QueueCustomerSchema, ask: user_message)
      end

      def extract_finish_fields(user_message)
        llm_chat(schema: FinishSessionSchema, ask: user_message)
      end

      def extract_customer_fields(user_message)
        llm_chat(schema: CustomerCreateSchema, ask: user_message)
      end

      def llm_chat(schema:, ask:)
        raw = RubyLLM.chat
          .with_instructions(schema::SYSTEM_PROMPT)
          .with_schema(schema)
          .ask(ask)
          .content

        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end
    end
  end
end
