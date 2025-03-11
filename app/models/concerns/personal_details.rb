# frozen_string_literal: true

module PersonalDetails
  extend ActiveSupport::Concern

  included do

    enum :gender, [
      :unknown,
      :female,
      :male
    ], prefix: true

    enum :civil_status, [
      :unknown,
      :single,
      :married,
      :divorced
    ], prefix: true

    validates :first_name, length: { in: 2..256, allow_blank: true }
    validates :last_name, length: { in: 2..256, allow_blank: true }

    def name=(value)
      nameable = Nameable.parse(value)
      self.first_name  = nameable.first
      self.last_name   = nameable.last
      self.middle_name = nameable.middle
      self.name_prefix = nameable.prefix
      self.name_suffix = nameable.suffix
      self.gender      ||= nameable.gender
      super(nameable.to_s)
    end

    def full_name
      [
        name_prefix,
        first_name,
        middle_name,
        last_name,
        name_suffix
      ].join(' ')
    end
  end
end
