# frozen_string_literal: true

module PersonalDetails
  extend ActiveSupport::Concern

  # rubocop:disable Metrics/BlockLength
  included do
    enum :gender,
      {unknown: 0, female: 1, male: 2},
      prefix: true

    validates :first_name, presence: true, length: {in: 2..256, allow_blank: true}, if: :first_name_required?
    validates :last_name, presence: true, length: {in: 2..256, allow_blank: true}, if: :last_name_required?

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
      ].compact_blank.join(" ")
    end

    def first_name_required?
      true
    end

    def last_name_required?
      true
    end
  end
  # rubocop:enable Metrics/BlockLength
end
