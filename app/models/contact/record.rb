# frozen_string_literal: true

module Contact
  class Record < ApplicationRecord
    include Hashid::Rails

    belongs_to :owner, polymorphic: true, optional: true

    validates :identity,
      uniqueness: {case_sensitive: false, scope: [:type, :owner_type]},
      presence: true

    scope :addresses, -> { where(type: "Contact::Address") }
    scope :numbers, -> { where(type: "Contact::Number") }
    scope :emails, -> { where(type: "Contact::Email") }
    scope :messengers, -> { where(type: "Contact::Messenger") }
    scope :primary, -> { where(primary: true) }
  end
end
