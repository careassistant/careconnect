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

  # contacts can be, email, phonenumber, address, messenger, instagram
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
