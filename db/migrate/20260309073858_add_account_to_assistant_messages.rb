# frozen_string_literal: true

class AddAccountToAssistantMessages < ActiveRecord::Migration[8.0]
  def change
    add_reference :assistant_messages, :account, null: true, foreign_key: false
  end
end
