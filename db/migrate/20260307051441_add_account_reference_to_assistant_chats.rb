# frozen_string_literal: true

class AddAccountReferenceToAssistantChats < ActiveRecord::Migration[8.0]
  def change
    add_reference :assistant_chats, :account, null: true, foreign_key: true
  end
end
