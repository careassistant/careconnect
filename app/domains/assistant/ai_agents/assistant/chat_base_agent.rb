# frozen_string_literal: true

module Assistant
  class ChatBaseAgent < RubyLLM::Agent
    chat_model Chat
    temperature 0

    # model "mistral-large-latest", provider: :mistral, assume_model_exists: true
    # model "mistral-medium-2505", provider: :mistral, assume_model_exists: true

    # model "claude-sonnet-4-6", provider: :anthropic, assume_model_exists: true
    # params cache_control: { type: 'ephemeral' }
    # with_params cache_control: { type: 'ephemeral' }

    TOON_PROMPT = <<~PROMPT
      Data format: **TOON (Token-Oriented Object Notation)**

      TOON is a compact, indentation-based format that encodes structured data like JSON but with fewer tokens.

      Rules:

      1. `key: value` — object field (no quotes needed on keys or values).
      2. `key:` alone on a line — nested object; child fields indented below.
      3. `key[N]: v1,v2,...` — inline primitive array of N elements.
      4. `key[N]{col1,col2,...}:` — tabular array of N objects; each row has values matching column order.
      5. Mixed arrays use `- ` prefix per item: `- value` for primitives, `- key: value` for objects.
      6. Indentation (2 spaces) represents nesting depth.

      Examples:

      Simple object with nested object:

        company:
          name: TechCorp
          address:
            city: Manila
            country: PH
          tags[3]: tech,saas,startup

          departments[2]{name}:
            Engineering
            Manager

          departments.employees[2]{dept,id,name}:
            Engineering,1,Alice
            Manager,1,John

      Tabular array (uniform objects):

        employees[3]{id,name,dept,active}:
          1,Alice,Engineering,true
          2,Bob,Sales,false
          3,Carol,Engineering,true

      Tabular array with flattened nested fields:

        events[3]{id,customer.code,customer.name,status}:
          1,C-ABC,Juan Cruz,queued
          2,C-DEF,Maria Lopez,in_session
          3,C-GHI,Pedro Reyes,done

      Mixed array (non-uniform items use `- ` prefix):

        items[3]:
          - 42
          - name: Alice
            role: admin
          - active
    PROMPT

    class << self

      def find_or_create_by!(account: nil, parent: nil, **kwargs)
        resolve_chat_record(account:, parent:) do |record|
          input_values, = partition_inputs(kwargs)
          apply_configuration(record, input_values:, persist_instructions: false)
          if record.previously_new_record?
            record.with_instructions(
              TOON_PROMPT,
              append: true
            )
          end
          record
        end
      end

      def resolve_chat_record(account:, parent:)
        record = Chat.status_open.recent.find_by(agent: name, account:, parent:)
        yield(record.presence || create_agent(account:, parent:))
      end

      def create_agent(account:, parent: nil)
        create(agent: name, account:, parent:)
      end

      def apply_env_llm_provider(mistral: "mistral-large-latest", deepseek: "deepseek-v4-flash")
        case ENV.fetch("LLM_PROVIDER", "MISTRAL")
        when "MISTRAL"
          # NOTE: https://mistral.ai/pricing#api
          model mistral, provider: :mistral, assume_model_exists: true
          # params cache_control: { type: 'ephemeral' }
        when "DEEPSEEK"
          model deepseek, provider: :deepseek, assume_model_exists: true
          # params(response_format: { type: 'json_object' })
        end
      end
    end
  end
end
