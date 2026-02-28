# frozen_string_literal: true

class CreateAssistantChats < ActiveRecord::Migration[8.0]
  def change
    create_table :assistant_chats, &:timestamps
  end
end
