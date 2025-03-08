# frozen_string_literal: true

class Contact::Record < ApplicationRecord
  belongs_to :owner, polymorphic: true, optional: true

  validates :identity, uniqueness: { case_sensitive: false, scope: [:type, :owner_type] },
                       presence: true
end
