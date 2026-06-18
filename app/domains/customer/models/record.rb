# frozen_string_literal: true

module Customer
  class Record < ApplicationRecord
    include VectorEmbedding
    include PersonalDetails
    include FullAddress
    include PgSearch
    include CodeHashids
    include PublicActivity::Common

    ORDINAL_DAYS = %w[
      first second third fourth fifth sixth seventh eighth ninth tenth
      eleventh twelfth thirteenth fourteenth fifteenth sixteenth seventeenth
      eighteenth nineteenth twentieth twenty-first twenty-second twenty-third
      twenty-fourth twenty-fifth twenty-sixth twenty-seventh twenty-eighth
      twenty-ninth thirtieth thirty-first
    ].freeze

    audited except: %i[embedding]

    code_hashids_fields(
      :full_name,
      :email,
      :msisdn,
      :full_address,
      :age,
      :birth_date,
      :joined_since,
      prefix: "C"
    )

    pg_search_scope(
      :search_name,
      against: [:name],
      using: {
        tsearch: {
          dictionary: "english",
          tsvector_column: "tsv_name"
        }
      }
    )

    to_string :ai,
      attributes: [
        :hashid,
        :full_name,
        :full_address,
        :msisdn,
        :email,
        :age,
        :birth_date,
        :created_at,
        :updated_at
      ]

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :name,
        :created_at,
        :bookings
      ]

    to_string :event,
      attributes: [:hashid, :full_name]

    embedding_attributes(
      :code,
      :full_name,
      :full_address,
      :msisdn,
      :email,
      :age,
      :birth_date,
      :created_at,
      :updated_at
    )

    has_many :booked_events, class_name: "Calendar::Event", as: :customer, dependent: :destroy
    validates :msisdn,
      length: {in: 6..256, allow_blank: true},
      phone: {
        possible: true,
        allow_blank: true,
        types: [:voip, :mobile],
        country_specifier: ->(_phone) { Country["PH"].alpha2 }
      }

    validates :email,
      length: {in: 6..256, allow_blank: true},
      format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true}

    validate :require_last_name_for_duplicate_anonymous, if: :duplicate_anonymous?, unless: :last_name?

    scope :today, -> { where(created_at: Time.zone.today.all_day) }
    scope :anonymous, -> { where(email: nil, msisdn: nil) }
    scope :identified, -> { where.not(email: nil).or(where.not(msisdn: nil)) }
    scope :similar_first_name, ->(name) { where("lower(first_name) = lower(?)", name) }
    scope :search,
      lambda { |query|
        q = query.to_s.strip
        return none if q.empty?

        sql_like = "%#{sanitize_sql_like(q)}%"
        where(code: q).or(where("name ILIKE ?", sql_like))
      }

    def last_name_required?
      false
    end

    def anonymous?
      email.blank? && msisdn.blank?
    end

    def joined_since
      if anonymous?
        date = created_at || Time.current
        date.strftime("%A, %B #{ORDINAL_DAYS[date.day - 1]}, %Y")
      end
    end

    def duplicate_anonymous?
      anonymous? && scope.anonymous.today.similar_first_name(name).exists?
    end

    def bookings
      booked_events
    end

    def hashid = code

    private

    def require_last_name_for_duplicate_anonymous
      errors.add(:last_name, :duplicate_anonymous)
    end
  end
end
