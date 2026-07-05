# frozen_string_literal: true

module ReAct
  class ToolCall < ApplicationRecord
    self.table_name = "assistant_tool_calls"

    acts_as_tool_call message: :message,
      message_class: "ReAct::Message",
      message_foreign_key: :assistant_message_id,
      result_foreign_key: :assistant_tool_call_id
  end
end
