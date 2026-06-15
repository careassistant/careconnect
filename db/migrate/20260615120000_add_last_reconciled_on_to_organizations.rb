# frozen_string_literal: true

class AddLastReconciledOnToOrganizations < ActiveRecord::Migration[8.0]
  def change
    add_column :organizations, :last_reconciled_on, :date
  end
end
