# frozen_string_literal: true

class User < ApplicationRecord
  VALID_USERNAME_REGEX = /\A[a-z0-9_.]+\z/

  devise :database_authenticatable,
    :registerable,
    :recoverable,
    :rememberable,
    :validatable,
    :confirmable,
    :lockable,
    :timeoutable,
    :trackable,
    :omniauthable

  has_many :identities

  validates :email, length: { in: 6..256, allow_blank: true },
                    format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true },
                    uniqueness: { case_sensitive: false }

  validates :user_name, length: { in: 4..256, allow_blank: true },
                        format: { with: VALID_USERNAME_REGEX, allow_blank: true },
                        uniqueness: { case_sensitive: false, allow_blank: true, scope: :active_organization_id },
                        presence: { unless: :email? }

  validates :first_name, length: { in: 2..256, allow_blank: true }
  validates :last_name, length: { in: 2..256, allow_blank: true }
end
