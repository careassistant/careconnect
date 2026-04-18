# frozen_string_literal: true

class RemoveAccountFkFromExecutionPlans < ActiveRecord::Migration[7.2]
  def change
    remove_foreign_key :assistant_execution_plans, :accounts
  end
end
