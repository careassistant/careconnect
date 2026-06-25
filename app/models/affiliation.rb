# frozen_string_literal: true

class Affiliation < ApplicationRecord
  include HashID

  self.table_name = "org_affiliations"

  hashid(
    salt: 'AccountOrgAffiliation',
    prefix: 'AO',
    code_charset: "BDFGHJKLMNQRSTVWXYZ123456789",
    length: 8
  )

  belongs_to :account
  belongs_to :organization

  flag :roles, %i[owner admin user]

  scope :current, -> { by_recently_switched.first }
  scope :by_recently_switched, -> { order(arel_table[:switched_at].desc.nulls_last, id: :asc) }

  def affiliated_organization
    organization.account_affiliation = self
    organization
  end
end
