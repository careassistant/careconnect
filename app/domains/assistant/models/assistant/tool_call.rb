# frozen_string_literal: true

module Assistant
  class ToolCall < ApplicationRecord
    acts_as_tool_call message: :assistant_message,
      message_class: 'Assistant::Message',
      message_foreign_key: :assistant_message_id,
      result_foreign_key: :assistant_tool_call_id
  end
end
