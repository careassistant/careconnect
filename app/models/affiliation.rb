# frozen_string_literal: true

class Affiliation < ApplicationRecord
  self.table_name = "org_affiliations"

  belongs_to :account
  belongs_to :organization

  flag :roles, %i[owner admin user]
end
