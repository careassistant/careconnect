# frozen_string_literal: true

module PersonalDetails
  extend ActiveSupport::Concern

  included do
    enum :gender,
      {unknown: 0, female: 1, male: 2},
      prefix: true

    enum :civil_status,
      {unknown: 0, single: 1, married: 2, divorced: 3},
      prefix: true

    validates :first_name, presence: true, length: {in: 2..256, allow_blank: true}
    validates :last_name, presence: true, length: {in: 2..256, allow_blank: true}

    def name=(value)
      if value.present?
        nameable         = Nameable.parse(value)
        self.first_name  = nameable.first
        self.last_name   = nameable.last
        self.middle_name = nameable.middle
        self.name_prefix = nameable.prefix
        self.name_suffix = nameable.suffix
        self.gender    ||= nameable.gender
      end
      super(nameable.to_s)
    end

    def full_name
      [
        name_prefix,
        first_name,
        middle_name,
        last_name,
        name_suffix
      ].select(&:present?).join(" ")
    end
  end
end
