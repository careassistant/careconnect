# frozen_string_literal: true

module Assistant
  class BaseAgent < RubyLLM::Agent
    chat_model Chat
    model "mistral-medium-2505", provider: :mistral, assume_model_exists: true
    temperature 0

    TOON_PROMPT = <<~PROMPT
      Data format: **TOON (Tabular Object-Oriented Notation)**

      TOON is a compact representation of structured data similar to JSON but optimized for tabular arrays.

      Rules:

      1. `key: value` represents an object field.
      2. `name[count]{col1,col2,...}:` defines an array of objects in table form.
      3. Each following row corresponds to one object with values matching the column order.
      4. Indentation represents nested objects or arrays.

      Example:

      company:
      name: TechCorp

      departments[2]{name}:
      Engineering
      Sales

      employees[3]{id,name,dept}:
      1,Alice,Engineering
      2,Bob,Engineering
      3,Carol,Sales

      Nested arrays inside objects:

      orders[2]{order_id,customer}:
      101,Alice
      102,Bob

      orders.items:
      items[3]{order_id,product,qty}:
      101,Keyboard,1
      101,Mouse,2
      102,Monitor,1

      Interpret this format as structured data similar to JSON objects and arrays.

      The following input will be provided in TOON format.
    PROMPT

    class << self

      def find_or_create_by!(account: nil, parent: nil, **kwargs)
        resolve_chat_record(account:, parent:) do |record|
          input_values, = partition_inputs(kwargs)
          apply_configuration(record, input_values:, persist_instructions: false)
          record # find(record.id)
        end
      end

      def resolve_chat_record(account:, parent:)
        record = Chat.status_open.recent.find_by(agent: name, account:, parent:)
        return create_agent(account:, parent:) if record.blank?
        yield(record)
      end

      def create_agent(account:, parent: nil)
        create(agent: name, account:, parent:)
      end
    end
  end
end
