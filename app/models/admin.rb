class Admin < ApplicationRecord
  CODE_CHARSET = "abcdefghijklmnopqrstuvwxyz" +
    "ABDEFGHIJKLMNOPQRSUVWXYZ" +
    "1234567890" +
    "_-!@#$%"

  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable,
    # :recoverable,
    :rememberable,
    :validatable,
    # :lockable,
    :timeoutable,
    :trackable,
    :omniauthable

  has_many :identities, as: :user, dependent: :destroy

  validates :email,
    length: {in: 6..256, allow_blank: true},
    format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true},
    uniqueness: {case_sensitive: false}

  class << self
    def register(email)
      password = if Rails.env.development?
                   "c@r3C0nnect"
                 else
                   Hashids.new(
                     email,
                     32,
                     CODE_CHARSET
                   ).encode(Time.zone.now.to_f)
                 end
      [email, password, create(email: email, password: password)]
    end
  end
end
