# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients record
  class Record < ApplicationRecord
    include PersonalDetails
    include FullAddress

    belongs_to :account, optional: true

    has_many :journals
    has_many :clinical_tests

    validates :msisdn, length: { in: 6..256, allow_blank: true },
                       presence: { unless: :email? },
                       phone: {
                         possible: true, allow_blank: true, types: [:voip, :mobile],
                         country_specifier: ->(_phone) { Country['PH'].alpha2 }
                       }

    validates :email, length: { in: 6..256, allow_blank: true },
                      format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true },
                      presence: { unless: :msisdn? }

    validates :code, presence: true, uniqueness: true

    attr_readonly :code

    before_validation do
      self.code = Hashids.new(
        [
          full_name,
          email,
          msisdn,
          full_address
        ].join(' '),
        3, CODE_CHARSET
      ).encode(Time.zone.now.year) if new_record?
    end
  end
end
