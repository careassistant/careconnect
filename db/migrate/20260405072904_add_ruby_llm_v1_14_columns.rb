# frozen_string_literal: true

class AddRubyLLMV114Columns < ActiveRecord::Migration[8.0]
  def change
    if column_exists?(:assistant_tool_calls, :thought_signature, :string)
      change_column :assistant_tool_calls, :thought_signature, :text
    end
  end
end
