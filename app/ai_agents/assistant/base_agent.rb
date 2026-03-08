# frozen_string_literal: true

module Assistant
  class BaseAgent < RubyLLM::Agent
    chat_model Chat
    model "mistral-medium-2505", provider: :mistral, assume_model_exists: true
    temperature 0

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
