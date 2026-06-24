# frozen_string_literal: true

class Affiliation < ApplicationRecord
  self.table_name = "org_affiliations"

  belongs_to :account
  belongs_to :organization

  flag :roles, %i[owner admin user]

  scope :current, -> { order(arel_table[:switched_at].desc.nulls_last, id: :asc).first }

  def affiliated_organization
    organization.account_affiliation = self
    organization
  end
end
