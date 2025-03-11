# frozen_string_literal: true
module UserLogin
  extend ActiveSupport::Concern

  included do

    devise :database_authenticatable,
      :registerable,
      :recoverable,
      :rememberable,
      :validatable,
      :confirmable,
      :lockable,
      :timeoutable,
      :trackable
      # :omniauthable

    has_many :identities, as: :user

    validates :email, length: { in: 6..256, allow_blank: true },
                      format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true },
                      uniqueness: { case_sensitive: false }
  end
end
