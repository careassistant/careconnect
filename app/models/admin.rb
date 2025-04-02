class Admin < ApplicationRecord
  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable
  devise :database_authenticatable,
    :recoverable,
    :rememberable,
    :validatable,
    :lockable,
    :timeoutable,
    :trackable,
    :omniauthable

  has_many :identities, as: :user, dependent: :destroy

  validates :email,
    length: {in: 6..256, allow_blank: true},
    format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true},
    uniqueness: {case_sensitive: false}
end
