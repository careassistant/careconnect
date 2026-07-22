# frozen_string_literal: true

class AddUniqueIndexToReActTasksRootChat < ActiveRecord::Migration[8.0]
  def change
    remove_index :re_act_tasks, :root_chat_id
    add_index :re_act_tasks, :root_chat_id, unique: true
  end
end
