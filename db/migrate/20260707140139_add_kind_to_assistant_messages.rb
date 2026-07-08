# frozen_string_literal: true

# ReAct: tags host-transcript-only messages (confirmation prompts, human
# decisions) that must render as normal role: assistant/user turns but never
# reach the model — see ReAct::Message::TAGGED_KINDS and
# ReAct::Chat#order_messages_for_llm. Additive, shared assistant_* table
# (same reasoning as 20260705100411_add_re_act_columns_to_assistant_tables).
class AddKindToAssistantMessages < ActiveRecord::Migration[8.0]
  def change
    add_column :assistant_messages, :kind, :string
    add_index :assistant_messages, :kind, where: "kind IS NOT NULL"
  end
end
