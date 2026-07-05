# frozen_string_literal: true

# ReAct v2 Phase 3 (design §3.1): the ReAct module shares the assistant_*
# tables. Additive only. The spec's check constraint and NOT NULL owner are
# enforced at the ReAct::Chat model level instead — Assistant rows (children
# with parent_id and no spawning tool call, chats without accounts) must
# remain valid.
class AddReActColumnsToAssistantTables < ActiveRecord::Migration[8.0]
  def change
    add_reference :assistant_chats, :spawning_tool_call,
      foreign_key: {to_table: :assistant_tool_calls}, index: true, null: true
    add_column :assistant_chats, :depth, :integer, default: 0, null: false
    add_column :assistant_chats, :goal, :text
    add_column :assistant_messages, :tool_success, :boolean
  end
end
