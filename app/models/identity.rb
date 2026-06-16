# frozen_string_literal: true

class Identity < ApplicationRecord
  enum :medium, {messenger: 0, instragram: 1, gmail: 2, apple: 3, webauthn: 4}, suffix: :id

  belongs_to :user, polymorphic: true

  with_options if: :webauthn_id? do
    validates :public_key, presence: true
    validates :sign_count,
      presence: true,
      numericality: {only_integer: true, greater_than_or_equal_to: 0}
  end
end
