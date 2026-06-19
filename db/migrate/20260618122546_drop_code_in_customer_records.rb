# frozen_string_literal: true

class DropCodeInCustomerRecords < ActiveRecord::Migration[8.0]
  def change
    remove_column :customer_records, :code
  end
end
