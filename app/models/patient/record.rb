# frozen_string_literal: true

module Patient
  class Record < ApplicationRecord
    include HasManyContacts

    enum gender: [
      :male,
      :female,
    ], _prefix: :gender

    belongs_to :owner, polymorphic: true, optional: true

    has_many :journals
    has_many :clinical_tests

    has_many :contacts, class_name: 'Contact::Record', as: :owner, dependent: :destroy do
      def address
        addresses.primary.first
      end

      def number
        numbers.primary.first
      end

      def email
        emails.primary.first
      end
    end

    def name=(value)
      nameable = Nameable.parse(value.tr('@', ' '))
      self.first_name  = nameable.first
      self.last_name   = nameable.last
      self.middle_name = nameable.middle
      self.name_prefix = nameable.prefix
      self.name_suffix = nameable.suffix
      super(nameable.to_s)
    end
  end
end
